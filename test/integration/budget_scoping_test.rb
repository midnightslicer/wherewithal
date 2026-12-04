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

  test "the assistant only ever reaches its own budget" do
    toolbox = Assistant::Toolbox.new(budgets(:smiths), user: users(:admin))
    assert_raises(Assistant::Toolbox::Refused) do
      toolbox.call("file_transaction", "transaction_id" => @secret.id, "file_as" => "income")
    end
    rows = toolbox.call("list_transactions", {})[:transactions]
    assert_not_includes rows.map { _1[:payee] }, "Jones Secret Vendor"
    assert_nil @secret.reload.filed_as
  end
end
