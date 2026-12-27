require "test_helper"

# The income boxes on the Month page, the menus, the API and the spreadsheet.
class IncomeBoxesPagesTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.current.noon # the same day on the budget's clock as on the test's
    sign_in users(:member)
    @budget = budgets(:smiths)
    @paycheck = income_sources(:paycheck)
  end

  def money(cents, payee: "GIS hosting")
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: SecureRandom.uuid, amount_cents: cents,
                                      status: "sent", counterparty_name: payee, occurred_at: Time.current, occurred_on: Date.current)
  end

  def side = @side ||= @budget.income_sources.create!(name: "Side business", amount: "", frequency: "monthly")

  test "income can be added blank; an unreadable amount says so in dollars" do
    post income_sources_path, params: { income_source: { name: "Side business", frequency: "monthly", amount: "" } }
    assert_equal "Added Side business: nothing to count on, so what comes in adds to its month.", flash[:notice]
    get plan_path
    assert_select ".item-meta", /Nothing to count on/

    post income_sources_path, params: { income_source: { name: "Big", frequency: "monthly", amount: "200000000" } }
    assert_response :unprocessable_content
    assert_select ".form-errors p", "Amount has to be less than $100,000,000"
    post income_sources_path, params: { income_source: { name: "", frequency: "monthly", amount: "lots" } }
    assert_select ".form-errors li", 2
  end

  test "each income is a box, and dropping a check on one grows the month" do
    side
    check = money(300_000)
    get root_path
    assert_equal [ @paycheck.id.to_s, side.id.to_s, "other" ], css_select(".plain-zones [data-as=income]").map { _1["data-income-from"] }
    assert_select ".plain-zones", /Transfer between accounts/
    post transaction_filing_path(check), params: { as: "income", income_from: side.id }, as: :turbo_stream
    assert_match "Filed GIS hosting under Side business.", response.body
    assert_equal 600_000, Budget.find(@budget.id).plan.income_planned_cents

    post transaction_filing_path(check), params: { to: "income-other" }
    assert check.reload.other_income
    get bank_transaction_path(check)
    assert_select "option[selected][value=income-other]"
    assert_select "option[value=income]", 0
  end

  test "another budget's income is a 404, on the page and the API" do
    theirs = budgets(:joneses).income_sources.create!(name: "Theirs", amount: "5", frequency: "monthly")
    check = money(5_000)
    post transaction_filing_path(check), params: { as: "income", income_from: theirs.id }
    assert_response :not_found
    key = @budget.api_keys.create!(user: users(:member), name: "Hermes", can_change: true)
    put "/api/v1/transactions/#{check.id}/filing", params: { file_as: "income", income_from: theirs.id }, headers: { "Authorization" => "Bearer #{key.token}" }, as: :json
    assert_response :not_found
    assert_nil check.reload.filed_as
  end

  test "the API files to a box, one at a time or in a batch, and says which" do
    key = @budget.api_keys.create!(user: users(:member), name: "Hermes", can_change: true)
    auth = { "Authorization" => "Bearer #{key.token}" }
    check, gift = money(300_000), money(10_000, payee: "Grandma")
    post "/api/v1/filings", params: { filings: [ { transaction_id: check.id, file_as: "income", income_from: side.id },
                                                 { transaction_id: gift.id, file_as: "income", income_from: "other" } ] }, headers: auth, as: :json
    assert_equal [ side.id, "other" ], response.parsed_body["transactions"].map { _1["income_from"] }
    get "/api/v1/months/current", headers: auth
    assert_equal [ 610_000, 10_000 ], response.parsed_body["income"].values_at("planned_cents", "other_cents")
    post "/api/v1/transactions", params: { payee: "Tips", amount: "20", direction: "in", file_as: "income", income_from: "other" }, headers: auth, as: :json
    assert_equal "other", response.parsed_body.dig("transaction", "income_from")
  end

  test "cash received goes to a box, and keeps it when it's changed" do
    side
    entry = { payee: "Client", amount: "20", occurred_on: Date.current, direction: "in", to: "income-#{side.id}" }
    post cash_transactions_path, params: { cash_entry: entry }
    cash = @budget.bank_transactions.find_by!(counterparty_name: "Client")
    get edit_cash_transaction_path(cash)
    assert_select "option[selected][value='income-#{side.id}']"
    patch cash_transaction_path(cash), params: { cash_entry: entry.merge(amount: "30") }
    assert_equal [ 3_000, side ], cash.reload.then { [ _1.amount_cents, _1.income_source ] }
    post cash_transactions_path, params: { cash_entry: entry.merge(to: "income-0") }
    assert_response :unprocessable_content
  end

  test "a spreadsheet says which income, and brings it back; an older one without it changes nothing" do
    check, gift = money(300_000), money(10_000, payee: "Grandma")
    check.file!(as: "income", income_from: side)
    gift.file!(as: "income", income_from: :other)
    @budget.reload
    csv = TransactionsCsv.generate(@budget, from: Date.current, to: Date.current)
    assert_match(/Income,Side business/, csv)
    assert_not TransactionsCsv::Import.new(@budget, csv, by: users(:member)).anything?
    assert_not TransactionsCsv::Import.new(@budget, csv.gsub("Income,Side business", "Income,"), by: users(:member)).anything?
    [ check, gift ].each(&:unfile!)
    TransactionsCsv::Import.new(@budget, csv, by: users(:member)).apply!
    assert_equal side, check.reload.income_source
    assert gift.reload.other_income
  end

  test "each income box opens the activity filed there, and only that" do
    money(300_000).file!(as: "income", income_from: side)
    money(10_000, payee: "Grandma").file!(as: "income", income_from: :other)
    month = Date.current.strftime("%Y-%m")
    get root_path
    assert_select ".plain-zones a[href=?]", bank_transactions_path(month: month, income: side.id), "Side business"
    assert_select ".plain-zones a[href=?]", bank_transactions_path(month: month, income: "other"), "Other income"

    get bank_transactions_path(month: month, income: side.id)
    assert_select "h1", "Side business"
    assert_equal [ "GIS hosting" ], css_select(".item-name").map { _1.text.strip }
    assert_select ".category-summary p", /\$3,000\s+received\z/
    assert_select "input[type=hidden][name=income][value='#{side.id}']"
    get bank_transactions_path(month: month, income: "other")
    assert_equal [ "Grandma" ], css_select(".item-name").map { _1.text.strip }
    get bank_transactions_path(month: month, income: @paycheck.id)
    assert_select ".category-summary p", /received of \$3,000 expected/
    assert_select ".empty-state", /Nothing filed under #{Regexp.escape(@paycheck.name)}/

    theirs = budgets(:joneses).income_sources.create!(name: "Theirs", amount: "5", frequency: "monthly")
    get bank_transactions_path(income: theirs.id)
    assert_response :not_found
  end
end
