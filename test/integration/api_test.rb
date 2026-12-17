require "test_helper"

# The API people's own agents use (Api::V1), with a key from the Agents page.
class ApiTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @budget = budgets(:smiths)
    @member = users(:member)
    @key = @budget.api_keys.create!(user: @member, name: "Hermes")
    @kroger = bank_transactions(:kroger)
    @groceries = categories(:groceries)
  end

  def auth(key = @key) = { "Authorization" => "Bearer #{key.token}" }

  def api_get(path, **params) = get(path, params: params, headers: auth)
  def api(method, path, body = {}, key: @key) = send(method, path, params: body, headers: auth(key), as: :json)
  def json = response.parsed_body

  # ----- Keys -----

  test "without a working key nothing is answered" do
    get api_v1_root_path
    assert_response :unauthorized
    assert_match "Bearer", response.headers["WWW-Authenticate"]
    assert_match "Agents page", json["error"]

    get api_v1_root_path, headers: { "Authorization" => "Bearer ww_#{'x' * 40}" }
    assert_response :unauthorized
    get api_v1_root_path, headers: { "Authorization" => "Bearer #{@key.token_digest}" } # the digest isn't the key
    assert_response :unauthorized
  end

  test "the overview says which budget, who the key acts as, and the ids to use" do
    api_get api_v1_root_path
    assert_response :success
    assert_equal "The Smiths", json.dig("budget", "name")
    assert_equal Date.current.strftime("%Y-%m"), json.dig("budget", "this_month")
    assert_equal({ "name" => "Hermes", "can_change" => true, "acts_as" => "Member" }, json["key"])
    assert_equal({ "version" => AgentSkill.version, "url" => "http://www.example.com/api/v1/skill" }, json["skill"])
    assert_equal AgentSkill.version, response.headers["X-Skill-Version"]
    assert_includes json["categories"].map { _1["name"] }, "Groceries"
    assert_equal [ "Rent", "Groceries", "Savings" ], json["categories"].map { _1["name"] }
    assert json["accounts"].any? { _1["id"] == bank_accounts(:smiths_checking).id }
    assert_not_nil @key.reload.last_used_at
  end

  test "a key stops working when its person leaves the budget" do
    budget_memberships(:member_smiths).destroy!
    get api_v1_root_path, headers: auth
    assert_response :unauthorized
    assert_not ApiKey.exists?(@key.id), "leaving takes the keys with it"
  end

  test "a read-only key reads but changes nothing" do
    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    get api_v1_transactions_path, headers: auth(reader)
    assert_response :success

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "income" }, key: reader
    assert_response :forbidden
    assert_match "only read", json["error"]
    api :post, api_v1_categories_path, { name: "Fun", amount: "50" }, key: reader
    assert_response :forbidden
    assert_nil @kroger.reload.filed_as
    assert_not @budget.categories.exists?(name: "Fun")
  end

  test "an unknown route and unreadable JSON get JSON errors" do
    api_get "/api/v1/nope"
    assert_response :not_found
    assert_match "no GET /api/v1/nope", json["error"]

    put api_v1_transaction_filing_path(@kroger), params: "{not json", headers: auth.merge("Content-Type" => "application/json")
    assert_response :bad_request
  end

  test "an agent fetches the skill with its key, and the version follows the templates" do
    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    get api_v1_skill_path, headers: auth(reader)
    assert_response :success
    assert_equal [ "SKILL.md", "reference/api.md" ], json["files"].keys
    assert_equal AgentSkill.version, json["version"]
    assert_match "version **`#{AgentSkill.version}`**", json.dig("files", "SKILL.md")
    assert_match "http://www.example.com/api/v1", json.dig("files", "SKILL.md")
    assert_match "skill folder named wherewithal", json["instructions"]
    assert_no_match reader.token, response.body
    assert_match(/\A\h{12}\z/, AgentSkill.version)
    assert_equal AgentSkill.compute_version, AgentSkill.version

    get api_v1_skill_path
    assert_response :unauthorized
  end

  # ----- Months -----

  test "a month shows the plan next to what happened, and its income can be set by hand" do
    api_get api_v1_month_path("current")
    assert_response :success
    assert_equal Date.current.strftime("%Y-%m"), json["month"]
    rent = json["categories"].find { _1["name"] == "Rent" }
    assert_equal 165_000, rent["spent_cents"]
    assert rent["must_pay"]
    usual = json.dig("income", "planned_cents")

    api :put, api_v1_month_income_path("current"), { amount: "$4,200" }
    assert_response :success
    assert_equal 420_000, json.dig("month", "income", "planned_cents")
    assert json.dig("month", "income", "set_by_hand")
    assert_match "now plans on $4,200", json["message"]

    api :delete, api_v1_month_income_path("current")
    assert_equal usual, json.dig("month", "income", "planned_cents")

    api :put, api_v1_month_income_path("current"), { amount: "lots" }
    assert_response :unprocessable_content
    assert_match "isn't an amount we can read", json["error"]
    api_get api_v1_month_path("2026-13")
    assert_response :unprocessable_content
    assert_match "isn't a month like", json["error"]
  end

  # ----- Transactions and filing -----

  test "transactions filter and page" do
    api_get api_v1_transactions_path, unsorted: true
    assert_equal [ @kroger.id ], json["transactions"].map { _1["id"] } & [ @kroger.id, bank_transactions(:rent_paid).id ]
    assert json["transactions"].all? { _1["filed_as"].nil? }

    api_get api_v1_transactions_path, search: "oak street"
    assert_equal [ "Oak Street Apartments" ], json["transactions"].map { _1["payee"] }
    assert_equal(-165_000, json["transactions"].first["amount_cents"])
    assert_equal "-$1,650", json["transactions"].first["amount"]

    api_get api_v1_transactions_path, limit: 1
    assert_equal 1, json["transactions"].size
    assert_equal 2, json["next_page"]

    api_get api_v1_transactions_path, category_id: categories(:rent).id, month: "current"
    assert_equal [ bank_transactions(:rent_paid).id ], json["transactions"].map { _1["id"] }

    api_get api_v1_transactions_path, from: "nope"
    assert_response :unprocessable_content
  end

  test "filing one transaction, remembering the payee, and putting it back" do
    twin = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-kroger-2", amount_cents: -2000,
                                             status: "sent", counterparty_name: "Kroger #618", occurred_at: Time.current, occurred_on: Date.current)

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category", category_id: @groceries.id, remember: true }
    assert_response :success
    assert_match "Filed Kroger #512 (-$123.45) under Groceries. 1 other from them went there too.", json["message"]
    @kroger.reload
    assert_equal [ "category", @groceries, "agent", @member ], [ @kroger.filed_as, @kroger.category, @kroger.filed_via, @kroger.filed_by ]
    assert_equal "Hermes", json.dig("transaction", "filed_by")
    assert_equal "rule", twin.reload.filed_via
    assert_equal "Hermes", @budget.filing_rules.find_by!(match: "kroger", category: @groceries).made_by_name

    # The name stays on what it did after its key is turned off.
    sign_in @member
    get bank_transaction_path(@kroger)
    assert_select ".detail-list dd", text: /Under\s+Groceries\s+by Hermes/
    get filing_rules_path
    assert_select "td", "Hermes"
    @key.destroy!
    get bank_transaction_path(@kroger)
    assert_select ".detail-list dd", text: /by Hermes/
    @key = @budget.api_keys.create!(user: @member, name: "Hermes again")

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "unsorted" }
    assert_nil @kroger.reload.filed_as
    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category" }
    assert_response :not_found
    assert_match "No category", json["error"]
    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "somewhere" }
    assert_response :unprocessable_content
    api :delete, api_v1_transaction_filing_path(bank_transactions(:rent_paid))
    assert_nil bank_transactions(:rent_paid).reload.filed_as
  end

  test "a batch of filings is all or nothing" do
    rent = bank_transactions(:rent_paid)
    api :post, api_v1_filings_path, { filings: [ { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id },
                                                 { transaction_id: rent.id, file_as: "category", category_id: 999_999 } ] }
    assert_response :not_found
    assert_match "Nothing was filed. Filing 2 (transaction #{rent.id})", json["error"]
    assert_nil @kroger.reload.filed_as

    api :post, api_v1_filings_path, { filings: [ { transaction_id: bank_transactions(:joneses_secret).id, file_as: "income" } ] }
    assert_response :not_found

    api :post, api_v1_filings_path, { filings: [ { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id },
                                                 { transaction_id: rent.id, file_as: "unsorted" } ] }
    assert_response :success
    assert_equal "Filed 2 transactions.", json["message"]
    assert_equal "Groceries", @kroger.reload.filing_label
    assert_nil rent.reload.filed_as

    api :post, api_v1_filings_path, { filings: "everything" }
    assert_response :unprocessable_content
  end

  test "cash can be added, changed and removed; bank transactions only filed" do
    api :post, api_v1_transactions_path, { payee: "Farmers market", amount: "30", file_as: "category", category_id: @groceries.id }
    assert_response :created
    assert_equal "Added Farmers market: $30 cash, under Groceries.", json["message"]
    cash = BankTransaction.find(json.dig("transaction", "id"))
    assert cash.cash?
    assert_equal [ -3000, "agent", @member, "Hermes" ], [ cash.amount_cents, cash.filed_via, cash.entered_by, cash.entered_by_name ]
    assert_equal "Hermes", json.dig("transaction", "entered_by")

    api :patch, api_v1_transaction_path(cash), { amount_cents: 3550, note: "Eggs too" }
    assert_response :success
    assert_equal [ -3550, "Eggs too", "Groceries" ], [ cash.reload.amount_cents, cash.note, cash.filing_label ]

    api :post, api_v1_transactions_path, { payee: "Lemonade", amount: "0" }
    assert_response :unprocessable_content
    assert_match "must be more than $0", json["error"]

    api :patch, api_v1_transaction_path(@kroger), { payee: "Not Kroger" }
    assert_response :unprocessable_content
    assert_match "Only cash", json["error"]
    api :delete, api_v1_transaction_path(@kroger)
    assert_response :unprocessable_content
    assert BankTransaction.exists?(@kroger.id)

    api :delete, api_v1_transaction_path(cash)
    assert_response :success
    assert_not BankTransaction.exists?(cash.id)
  end

  # ----- The plan -----

  test "categories are added, changed, ordered and removed with the plan's own rules" do
    pushes = []
    original = Notifier.method(:notify)
    Notifier.define_singleton_method(:notify) { |user, **note| pushes << [ user, note[:title] ] }
    begin
      api :post, api_v1_categories_path, { name: "Haircuts", amount: "$60" }
    ensure
      Notifier.define_singleton_method(:notify, original)
    end
    assert_equal [ [ users(:admin), "Hermes added Haircuts to the plan" ] ], pushes, "the others hear, by the agent's name"
    assert_response :created
    assert_equal "Added Haircuts: $60 a month.", json["message"]
    haircuts = Category.find(json.dig("category", "id"))

    api :post, api_v1_categories_path, { name: "Car insurance", plan_type: "bill", amount_cents: 90_000, every_months: 6,
                                         due_month: (Date.current >> 3).strftime("%Y-%m"), must_pay: true }
    assert_response :created
    assert_equal "$900 every 6 months", json.dig("category", "plan")
    assert json.dig("category", "carry_over")

    api :post, api_v1_categories_path, { name: "Giving", plan_type: "percent", percent: 10 }
    assert_equal 10.0, json.dig("category", "percent")

    api :post, api_v1_categories_path, { name: "groceries", amount: "10" }
    assert_response :unprocessable_content
    assert_match "already a category", json["error"]
    api :post, api_v1_categories_path, { name: "Taxes", plan_type: "bill", amount: "500" }
    assert_response :unprocessable_content
    api :post, api_v1_categories_path, { name: "Nothing" }
    assert_response :unprocessable_content
    assert_match "Send amount", json["error"]

    api :patch, api_v1_category_path(haircuts), { carry_over: true }
    assert_response :success
    assert_equal [ "Haircuts", 6000, true ], [ haircuts.reload.name, haircuts.amount_cents, haircuts.carry_over? ]

    ids = @budget.categories.reload.map(&:id).reverse
    api :put, order_api_v1_categories_path, { ids: ids }
    assert_equal ids, json["categories"].map { _1["id"] }

    api :delete, api_v1_category_path(haircuts)
    assert_response :success
    assert_not Category.exists?(haircuts.id)
    api :delete, api_v1_category_path(categories(:rent)) # money was filed under it: archived
    assert categories(:rent).reload.archived_at
  end

  test "income is added, changed and removed" do
    api :post, api_v1_income_sources_path, { name: "Side gig", amount: "1,000", frequency: "varies", plans_on: "amount" }
    assert_response :created
    assert_match "it varies, counting on $1,000 a month", json["message"]
    gig = IncomeSource.find(json.dig("income_source", "id"))

    api :patch, api_v1_income_source_path(gig), { frequency: "biweekly" }
    assert_equal [ "biweekly", 100_000 ], [ gig.reload.frequency, gig.amount_cents ]
    assert_match "about $2,166.67 a month", json["message"]

    api :patch, api_v1_income_source_path(gig), { frequency: "fortnightly" }
    assert_response :unprocessable_content
    api :post, api_v1_income_sources_path, { name: "Mystery" }
    assert_response :unprocessable_content

    api :delete, api_v1_income_source_path(gig)
    assert_not IncomeSource.exists?(gig.id)
  end

  test "rules are listed and forgotten" do
    rule = @budget.filing_rules.create!(match: "kroger", filed_as: "category", category: @groceries, created_by: @member)
    api_get api_v1_rules_path
    assert_equal [ { "id" => rule.id, "payee" => "kroger", "filed_as" => "category", "category_id" => @groceries.id,
                     "files_under" => "Groceries", "made_by" => "Member" } ], json["rules"] # a rule a person made
    api :delete, api_v1_rule_path(rule)
    assert_not FilingRule.exists?(rule.id)
  end

  test "accounts can be left out of the budget, and a refresh started" do
    account = bank_accounts(:smiths_checking)
    api :patch, api_v1_account_path(account), { included: false }
    assert_response :success
    assert_not account.reload.included?
    assert_match "no longer counts", json["message"]

    assert_enqueued_with(job: BankRefreshJob) do
      api :post, api_v1_refresh_path
    end
    assert_response :accepted
  end
end
