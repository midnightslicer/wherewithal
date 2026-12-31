require "test_helper"

class PaybacksTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:member) }

  def amc_charge(amount_cents: -8000, filed: true)
    charge = budgets(:smiths).bank_transactions.create!(
      bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-amc-#{SecureRandom.hex(4)}",
      amount_cents: amount_cents, status: "sent", counterparty_name: "AMC Theatres",
      occurred_at: Date.current.beginning_of_month.change(hour: 12).to_time, occurred_on: Date.current.beginning_of_month)
    charge.file!(as: "category", category: categories(:groceries), by: users(:member)) if filed
    charge
  end

  def money_in(payee, amount_cents, mercury_id: "txn-in-#{SecureRandom.hex(4)}")
    budgets(:smiths).bank_transactions.create!(
      bank_account: bank_accounts(:smiths_checking), mercury_id: mercury_id,
      amount_cents: amount_cents, status: "sent", counterparty_name: payee,
      occurred_at: Date.current.beginning_of_month.change(hour: 12).to_time, occurred_on: Date.current.beginning_of_month)
  end

  def add_payback(charge, **attributes)
    post transaction_paybacks_path(charge), params: { payback: {
      name: "Priya", owed: "20", paid: "", method: "", payment_transaction_id: "",
      occurred_on: Date.current.beginning_of_month.to_s, note: ""
    }.merge(attributes) }
  end

  def spent_in_groceries
    budgets(:smiths).plan(Date.current.beginning_of_month).lines.find { _1.category == categories(:groceries) }.spent_cents
  end

  test "the paybacks section appears on a charge waiting in the tray, not on money in" do
    charge = amc_charge(filed: false)
    get bank_transaction_path(charge)
    assert_select ".payback-panel", 1
    assert_select "h2", text: /Who's paying you back/
    assert_select "form[action=?]", transaction_paybacks_path(charge)

    get bank_transaction_path(money_in("Zelle from Sam", 2000))
    assert_select ".payback-panel", 0
  end

  test "a payback on an unsorted charge leaves it in the tray and moves no money" do
    charge = amc_charge(filed: false)
    add_payback(charge, name: "Priya", owed: "20")
    assert_redirected_to bank_transaction_path(charge)
    assert_nil charge.reload.filed_as
    get bank_transaction_path(charge)
    assert_select ".payback-list", /Priya/
    assert_select ".payback-list", /Not paid yet/
    assert_select ".payback-totals", /\$20 still to come/
    assert_equal 0, spent_in_groceries, "an unsorted charge isn't spent yet"
  end

  test "linking a Zelle payment while unsorted keeps it in the tray until the charge is sorted" do
    charge = amc_charge(filed: false)
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    assert_redirected_to bank_transaction_path(charge)
    assert charge.reload.paybacks.sole.paid?
    assert_nil zelle.reload.filed_as, "the payment waits with the charge"

    post transaction_filing_path(charge), params: { to: "category-#{categories(:groceries).id}" }
    assert_redirected_to root_path
    assert_equal categories(:groceries), charge.reload.single_category
    assert_equal categories(:groceries), zelle.reload.single_category, "sorting the charge sorts its payments"
    assert_equal 6000, spent_in_groceries
  end

  test "a cash payment added while unsorted also waits, then files with the charge" do
    charge = amc_charge(filed: false)
    add_payback(charge, name: "Priya", owed: "20", paid: "20", method: "cash", add_cash_payment: "1")
    assert_redirected_to bank_transaction_path(charge)
    cash = budgets(:smiths).bank_transactions.where(counterparty_name: "Priya").sole
    assert_nil cash.reload.filed_as

    post transaction_filing_path(charge), params: { to: "category-#{categories(:groceries).id}" }
    assert_equal categories(:groceries), cash.reload.single_category
    assert_equal 6000, spent_in_groceries
  end

  test "putting a sorted charge back in the tray sends its linked payments back too" do
    charge = amc_charge(filed: false)
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    post transaction_filing_path(charge), params: { to: "category-#{categories(:groceries).id}" }
    assert_equal categories(:groceries), zelle.reload.single_category

    delete transaction_filing_path(charge)
    assert_nil charge.reload.filed_as
    assert_nil zelle.reload.filed_as
  end

  test "a payment that arrives next month can still be linked, and files with the charge then" do
    charge = amc_charge(filed: false)
    january = Date.current.next_month.beginning_of_month + 2.days
    travel_to(january.change(hour: 12).to_time) do
      zelle = budgets(:smiths).bank_transactions.create!(
        bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-zelle-january",
        amount_cents: 2000, status: "sent", counterparty_name: "Zelle from Sam",
        occurred_at: january.change(hour: 12).to_time, occurred_on: january)
      get bank_transaction_path(charge)
      assert_select "select[name='payback[payment_transaction_id]'] option[value=?]", zelle.id.to_s

      add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s,
                  occurred_on: january.to_s)
      assert_redirected_to bank_transaction_path(charge)
      assert charge.reload.paybacks.sole.paid?

      post transaction_filing_path(charge), params: { to: "category-#{categories(:groceries).id}" }
      assert_equal categories(:groceries), zelle.reload.single_category
    end
    # Each month counts what happened in it: the charge in its month, the
    # January payment in January's.
    assert_equal 8000, spent_in_groceries
    january_line = budgets(:smiths).plan(Date.current.next_month.beginning_of_month).lines.find { _1.category == categories(:groceries) }
    assert_equal(-2000, january_line.spent_cents)
  end

  test "linking a Zelle payment files it under the charge's category and nets the month" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 2000)
    get bank_transaction_path(charge)
    assert_select "select[name='payback[payment_transaction_id]'] option[value=?]", zelle.id.to_s, text: /Zelle from Sam/

    add_payback(charge, name: "Sam", owed: "20", paid: "", method: "zelle", payment_transaction_id: zelle.id.to_s)
    assert_redirected_to bank_transaction_path(charge)
    assert_match(/Sam paid \$20 back/, flash[:notice])

    payback = charge.reload.paybacks.sole
    assert_equal [ 2000, 2000 ], [ payback.owed_cents, payback.paid_cents ]
    assert payback.paid?
    assert_equal zelle, payback.payment_transaction
    assert_equal categories(:groceries), zelle.reload.single_category
    assert_equal 6000, spent_in_groceries, "only your own share of the tickets counts"
    get bank_transaction_path(zelle)
    assert_select ".detail-list", /Payback from Sam for AMC Theatres/
  end

  test "a partial Zelle payment leaves the rest still to come" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 1200)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    payback = charge.reload.paybacks.sole
    assert payback.partly_paid?
    assert_equal 800, payback.remaining_cents
    assert_equal 6800, spent_in_groceries
  end

  test "a cash payment is added as cash and filed under the charge's category" do
    charge = amc_charge
    add_payback(charge, name: "Priya", owed: "20", paid: "20", method: "cash", add_cash_payment: "1")
    assert_redirected_to bank_transaction_path(charge)
    assert_match(/Priya paid \$20 back/, flash[:notice])

    cash = budgets(:smiths).bank_transactions.where(counterparty_name: "Priya").sole
    assert cash.cash?
    assert_equal 2000, cash.amount_cents
    assert_equal categories(:groceries), cash.single_category
    assert_equal cash, charge.reload.paybacks.sole.payment_transaction
    assert_equal 6000, spent_in_groceries
  end

  test "on a split charge a linked payment stays in the tray to file by hand" do
    charge = amc_charge
    charge.split!(slices: [
      { category: categories(:groceries), amount_cents: -5000 },
      { category: categories(:savings), amount_cents: -3000 }
    ], by: users(:member))
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    assert_redirected_to bank_transaction_path(charge)
    assert charge.reload.paybacks.sole.paid?
    assert_nil zelle.reload.filed_as, "no one category to offset it against"
    assert_equal 5000, spent_in_groceries
  end

  test "removing a cash payment puts its payback back to owing" do
    charge = amc_charge
    add_payback(charge, name: "Priya", owed: "20", paid: "20", method: "cash", add_cash_payment: "1")
    cash = budgets(:smiths).bank_transactions.where(counterparty_name: "Priya").sole
    delete cash_transaction_path(cash)
    assert_redirected_to bank_transactions_path(month: Date.current.strftime("%Y-%m"))
    payback = charge.reload.paybacks.sole
    assert payback.unpaid?
    assert_nil payback.payment_transaction_id
    assert_equal 8000, spent_in_groceries
  end

  test "what everyone owes can't add up to more than the charge" do
    charge = amc_charge
    add_payback(charge, name: "Priya", owed: "60")
    assert_redirected_to bank_transaction_path(charge)
    add_payback(charge, name: "Sam", owed: "30")
    assert_response :unprocessable_content
    assert_select ".payback-panel", /Priya/
    assert_equal [ "Priya" ], charge.reload.paybacks.map(&:name)
  end

  test "paid can't be more than owed, and a name can't be added twice" do
    charge = amc_charge
    add_payback(charge, name: "Priya", owed: "20", paid: "25", method: "cash")
    assert_response :unprocessable_content
    assert_empty charge.reload.paybacks

    add_payback(charge, name: "Priya", owed: "20")
    assert_redirected_to bank_transaction_path(charge)
    add_payback(charge, name: "priya", owed: "10")
    assert_response :unprocessable_content
    assert_equal 1, charge.reload.paybacks.count
  end

  test "one payment can't pay back two people" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    assert_redirected_to bank_transaction_path(charge)

    add_payback(charge, name: "Priya", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    assert_response :unprocessable_content
    assert_equal [ "Sam" ], charge.reload.paybacks.map(&:name)
    assert_equal categories(:groceries), zelle.reload.single_category, "the first link is untouched"
  end

  test "changing a payback can mark it paid by hand, and clearing its payment puts it back in the tray" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    payback = charge.reload.paybacks.sole

    patch transaction_payback_path(charge, payback), params: { payback: {
      name: "Sam", owed: "20", paid: "20", method: "zelle", payment_transaction_id: "", occurred_on: Date.current.to_s, note: ""
    } }
    assert_redirected_to bank_transaction_path(charge)
    assert payback.reload.paid?
    assert_nil payback.payment_transaction
    assert_nil zelle.reload.filed_as, "the payment is waiting to be sorted again"

    patch transaction_payback_path(charge, payback), params: { payback: {
      name: "Sam", owed: "20", paid: "0", method: "", payment_transaction_id: "", occurred_on: Date.current.to_s, note: ""
    } }
    assert_redirected_to bank_transaction_path(charge)
    assert payback.reload.unpaid?
  end

  test "removing a linked payback puts its payment back in the tray" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 2000)
    add_payback(charge, name: "Sam", owed: "20", method: "zelle", payment_transaction_id: zelle.id.to_s)
    payback = charge.reload.paybacks.sole

    delete transaction_payback_path(charge, payback)
    assert_redirected_to bank_transaction_path(charge)
    assert_empty charge.reload.paybacks
    assert_nil zelle.reload.filed_as
    assert_equal 8000, spent_in_groceries
  end

  test "another budget's charge and payback are 404s" do
    add_payback(bank_transactions(:joneses_secret))
    assert_response :not_found

    charge = amc_charge
    add_payback(charge, name: "Priya", owed: "20")
    payback = charge.reload.paybacks.sole
    patch transaction_payback_path(bank_transactions(:joneses_secret), payback), params: { payback: { name: "Priya", owed: "20" } }
    assert_response :not_found
    assert_equal "Priya", payback.reload.name
  end

  test "a linked payment must match the amount paid" do
    charge = amc_charge
    zelle = money_in("Zelle from Sam", 2000)
    assert_not Payback.new(budget: budgets(:smiths), bank_transaction: charge, payment_transaction: zelle,
                           name: "Sam", owed_cents: 2000, paid_cents: 1000, method: "zelle").valid?
  end
end
