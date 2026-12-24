require "test_helper"

class CashTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.current.noon # the budget's day and the test's (UTC) are the same one
    sign_in users(:member)
    @budget = budgets(:smiths)
  end

  def groceries_spent = @budget.plan(Date.current).lines.find { _1.category.name == "Groceries" }.spent_cents

  test "cash spent is typed in, filed at once, and counts in its month" do
    get root_path
    assert_select "a.tray-cash[href=?]", new_cash_transaction_path

    get new_cash_transaction_path
    assert_select "input[type=radio][name='cash_entry[direction]'][value=out][checked]"

    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "$12.50", payee: "Farmers market",
                                                         occurred_on: Date.current.to_s, to: "category-#{categories(:groceries).id}" } }
    assert_redirected_to root_path(month: Date.current.strftime("%Y-%m"))
    assert_equal "Added Farmers market: $12.50 cash, under Groceries.", flash[:notice]

    cash = @budget.bank_transactions.find_by!(counterparty_name: "Farmers market")
    assert_equal [ -1250, "category", users(:member), users(:member) ], [ cash.amount_cents, cash.filed_as, cash.filed_by, cash.entered_by ]
    assert cash.cash?
    assert_equal "Cash", cash.bank_account.label
    assert_equal 1250, groceries_spent

    # A second entry reuses the one Cash account.
    post cash_transactions_path, params: { cash_entry: { direction: "in", amount: "20", payee: "Sold the old bike",
                                                         occurred_on: Date.current.to_s, to: "income" } }
    assert_equal 1, @budget.bank_accounts.where(account_type: "cash").count
    assert_equal 2000, @budget.bank_transactions.find_by!(counterparty_name: "Sold the old bike").amount_cents
  end

  test "changing and removing cash, but never a bank transaction" do
    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "8", payee: "Lunch", occurred_on: Date.current.to_s, to: "" } }
    cash = @budget.bank_transactions.find_by!(counterparty_name: "Lunch")
    assert_not cash.sorted?

    get bank_transaction_path(cash)
    assert_select "a[href=?]", edit_cash_transaction_path(cash)
    patch cash_transaction_path(cash), params: { cash_entry: { direction: "out", amount: "9.25", payee: "Lunch out",
                                                               occurred_on: Date.current.to_s, to: "category-#{categories(:groceries).id}" } }
    assert_redirected_to bank_transaction_path(cash)
    assert_equal [ -925, "Lunch out", "category" ], cash.reload.then { [ _1.amount_cents, _1.payee, _1.filed_as ] }

    delete cash_transaction_path(cash)
    assert_not BankTransaction.exists?(cash.id)

    get edit_cash_transaction_path(bank_transactions(:kroger))
    assert_response :not_found
    get bank_transaction_path(bank_transactions(:kroger))
    assert_select "a[href=?]", edit_cash_transaction_path(bank_transactions(:kroger)), count: 0
  end

  test "what can't be read isn't saved" do
    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "lots", payee: "", occurred_on: (Date.current + 3).to_s,
                                                         to: "category-#{categories(:joneses_payroll).id}" } }
    assert_response :unprocessable_content
    assert_select ".form-errors, .flash-alert, [role=alert]", /amount we can read/
    assert_empty @budget.bank_transactions.where(kind: "cash")
  end

  test "another budget's cash is a 404" do
    jones_cash = budgets(:joneses).bank_transactions.create!(bank_account: BankAccount.cash_for(budgets(:joneses)), mercury_id: "cash-x",
                                                             amount_cents: -500, status: "sent", kind: "cash", counterparty_name: "Secret",
                                                             occurred_at: Time.current, occurred_on: Date.current)
    get edit_cash_transaction_path(jones_cash)
    assert_response :not_found
    delete cash_transaction_path(jones_cash)
    assert_response :not_found
    assert BankTransaction.exists?(jones_cash.id)
  end
end
