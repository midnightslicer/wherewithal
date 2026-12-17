require "test_helper"

# The one rule: a budget's money is only ever seen by the people on it.
# Another budget's things are a 404 (never a 403, which would say they
# exist), whoever asks, admins included.
class BudgetScopingTest < ActionDispatch::IntegrationTest
  setup do
    @secret = bank_transactions(:joneses_secret)
    sign_in users(:admin) # an admin, but not on the Joneses' budget
  end

  test "another budget's transactions, categories and connections are 404s" do
    get bank_transaction_path(@secret)
    assert_response :not_found
    assert_select "h1", "Nothing here"

    get edit_category_path(categories(:joneses_payroll))
    assert_response :not_found

    patch mercury_connection_path(mercury_connections(:joneses_business)), params: { mercury_connection: { name: "Mine now" } }
    assert_response :not_found
    assert_equal "Business", mercury_connections(:joneses_business).reload.name

    patch bank_account_setting_path(bank_accounts(:joneses_checking)), params: { bank_account: { included: "0" } }
    assert_response :not_found
    assert bank_accounts(:joneses_checking).reload.included?
  end

  test "filing another budget's transaction is a 404 with an empty body for Turbo" do
    post transaction_filing_path(@secret), params: { as: "income" },
                                           headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_response :not_found
    assert_empty response.body
    assert_nil @secret.reload.filed_as
  end

  test "can't file into another budget's category" do
    post transaction_filing_path(bank_transactions(:kroger)), params: { as: "category", category_id: categories(:joneses_payroll).id }
    assert_response :not_found
    assert_nil bank_transactions(:kroger).reload.filed_as
  end

  test "split categories, refund charges and mixed-payee transactions stay on their budget" do
    transaction = bank_transactions(:kroger)
    assert_raises(ActiveRecord::RecordInvalid) do
      transaction.split!(slices: [ { category: categories(:groceries), amount_cents: -12_000 },
                                   { category: categories(:joneses_payroll), amount_cents: -345 } ], by: users(:admin))
    end
    assert_raises(ActiveRecord::RecordInvalid) do
      transaction.split!(slices: [ { category: categories(:groceries), amount_cents: -12_345 } ],
                         refund_of: @secret, by: users(:admin))
    end
    assert_empty transaction.reload.slices
  end

  test "switching to a budget you aren't on does nothing" do
    post switch_budget_path, params: { budget_id: budgets(:joneses).id }
    get bank_transactions_path
    assert_select ".item-name", text: "Jones Secret Vendor", count: 0
    assert_select ".item-name", text: /Kroger/
  end

  test "?budget= for a budget you aren't on doesn't switch to it" do
    get root_path(budget: budgets(:joneses).id)
    follow_redirect! if response.redirect?
    assert_response :success
    assert_select "h2", text: /Payroll/, count: 0
    assert_no_match "Jones Secret Vendor", response.body
  end

  test "the admin pages show who's on a budget, never its money" do
    get admin_root_path
    assert_response :success
    get edit_admin_budget_path(budgets(:joneses))
    assert_response :success
    assert_match "Outsider Jones", response.body
    [ "Jones Secret Vendor", "$7,777.77", "Payroll", "$9,999.99", "Operating" ].each do |money|
      assert_no_match money, response.body
    end
  end

  test "an agent's key only ever reaches its own budget" do
    key = budgets(:smiths).api_keys.create!(user: users(:admin), name: "Agent")
    auth = { "Authorization" => "Bearer #{key.token}" }

    put api_v1_transaction_filing_path(@secret), params: { file_as: "income" }, headers: auth, as: :json
    assert_response :not_found
    get api_v1_transaction_path(@secret), headers: auth
    assert_response :not_found
    get api_v1_transactions_path, params: { include_uncounted: true, limit: 500 }, headers: auth
    assert_not_includes response.parsed_body["transactions"].map { _1["payee"] }, "Jones Secret Vendor"
    patch api_v1_category_path(categories(:joneses_payroll)), params: { name: "Mine" }, headers: auth, as: :json
    assert_response :not_found
    get api_v1_transactions_path, params: { category_id: categories(:joneses_payroll).id }, headers: auth
    assert_response :not_found
    patch api_v1_account_path(@secret.bank_account), params: { included: false }, headers: auth, as: :json
    assert_response :not_found
    assert_nil @secret.reload.filed_as
  end
end
