require "test_helper"

class HomeTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:member) }

  test "the month page has the tray and every place to drop into, and stays out of search engines" do
    get root_path
    assert_response :success
    assert_select "nav.nav .nav-brand", text: /Wherewithal/
    assert_select "meta[name=robots][content='noindex, nofollow']"
    assert_select ".tray-item", 1
    assert_select ".tray-item .item-name", "Kroger #512"
    assert_select ".tray-item .amount-out", /\A\u2212\$/ # money out: red, with a minus sign
    assert_select ".envelope[data-as=category]", 3
    assert_select ".drop-zone[data-as=income]"
    assert_select ".drop-zone[data-as=transfer]"
    assert_select ".file-sheet .sheet-zone", 6 # the phone's sheet: the paycheck, other income, transfer and the three categories
  end

  test "a bank that stopped working is shown until it's reconnected, and no longer" do
    connection = budgets(:smiths).mercury_connections.create!(name: "Personal", api_token: "abc", added_by: users(:member))
    connection.record_failure!("Mercury didn't accept Personal's token.")
    get root_path
    assert_select ".page-alert", /didn't accept Personal's token/
    assert_select ".page-alert a[href=?]", bank_accounts_path

    connection.replace_token!("def")
    get root_path
    assert_select ".page-alert", 0
  end

  test "the tray stays light: no form per card, and one copy of the grip's drawing" do
    get root_path
    kroger = bank_transactions(:kroger)
    # Without JavaScript a card's "File" goes to its own page, which has the form.
    assert_select ".tray-item a.file-menu[href=?]", bank_transaction_path(kroger)
    assert_select ".tray-item form", 0
    assert_select ".tray-item .sort-handle svg use[href='#icon-def-grip']"
    assert_select "svg[hidden] symbol#icon-def-grip", 1
  end

  test "Remember for next time is only in a card's sheet, and starts off" do
    get root_path
    assert_select ".page-header .refresh-status", 0 # the bank sync is at the bottom
    # No switch over the whole tray: the one in the sheet (or panel beside
    # the card) is the only one, and it is off.
    assert_select ".tray input.switch", 0
    assert_select ".file-sheet input.switch[name=remember_here]:not([checked])", 1
    # The old cookie that used to carry the choice from card to card no
    # longer turns it on.
    cookies[:filing_remember] = "1"
    get root_path
    assert_select ".file-sheet input.switch[name=remember_here]:not([checked])", 1
    # The transaction's own page, the no-JavaScript route to the same
    # choice, starts off too.
    get bank_transaction_path(bank_transactions(:kroger))
    assert_select "input[type=checkbox][name=remember]:not([checked])", 1
  end

  test "dropping a transaction on a category files it and answers with a turbo stream" do
    kroger = bank_transactions(:kroger)
    post transaction_filing_path(kroger), params: { as: "category", category_id: categories(:groceries).id, remember: "1" },
                                          headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_match "Filed Kroger #512 under Groceries", response.body
    assert_match %(action="refresh"), response.body

    kroger.reload
    assert_equal [ "category", categories(:groceries), users(:member), "person" ], [ kroger.filed_as, kroger.single_category, kroger.filed_by, kroger.filed_via ]
    rule = budgets(:smiths).filing_rules.sole
    assert_equal [ "kroger", categories(:groceries) ], [ rule.match, rule.category ]
  end

  test "the menu files too, without JavaScript, and remembering is optional" do
    post transaction_filing_path(bank_transactions(:kroger)), params: { to: "transfer", remember: "0" }
    assert_redirected_to root_path
    assert_equal "transfer", bank_transactions(:kroger).reload.filed_as
    assert_empty budgets(:smiths).filing_rules
  end

  test "a remembered payee files the rest of the tray, and the next one on arrival" do
    smiths = budgets(:smiths)
    second = smiths.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-kroger-2", amount_cents: -500,
                                              status: "sent", counterparty_name: "KROGER #977", occurred_at: Time.current, occurred_on: Date.current)
    post transaction_filing_path(bank_transactions(:kroger)), params: { as: "category", category_id: categories(:groceries).id, remember: "1" }
    assert_equal categories(:groceries), second.reload.single_category
    assert_equal "rule", second.filed_via
  end

  test "putting one back in the tray" do
    delete transaction_filing_path(bank_transactions(:rent_paid))
    assert_nil bank_transactions(:rent_paid).reload.filed_as
  end

  test "a filed transaction's page puts it back in the tray from the filing form" do
    get bank_transaction_path(bank_transactions(:rent_paid))
    assert_select "form[action=?] .form-actions button[name=_method][value=delete]", transaction_filing_path(bank_transactions(:rent_paid)),
                  text: "Put it back in the tray"
    # What that button sends: the whole form, with _method=delete.
    post transaction_filing_path(bank_transactions(:rent_paid)), params: { _method: "delete", to: "category-#{categories(:rent).id}", remember: "0" },
                                                                 headers: { "Accept" => "text/vnd.turbo-stream.html, text/html" }
    assert_nil bank_transactions(:rent_paid).reload.filed_as
    assert_redirected_to root_path
    assert_equal "#{bank_transactions(:rent_paid).payee} is back in the tray.", flash[:notice]
  end

  test "an unknown filing is refused" do
    post transaction_filing_path(bank_transactions(:kroger)), params: { as: "nonsense" }
    assert_response :unprocessable_content
  end

  test "looking back at another month" do
    get root_path(month: Date.current.prev_month.strftime("%Y-%m"))
    assert_response :success
    assert_select "h1", Date.current.prev_month.strftime("%B %Y")
    assert_select ".tray-item", 1 # the tray is everything unsorted, whichever month you're looking at
  end

  test "a category can be changed from its own page, and saving goes back there" do
    rent = categories(:rent)
    month = Date.current.strftime("%Y-%m")
    get bank_transactions_path(category: rent.id, month: month)
    assert_select ".category-summary a[href=?]", edit_category_path(rent, activity: month), text: /Change Rent/

    get edit_category_path(rent, activity: month)
    assert_select "input[type=hidden][name=activity][value=?]", month
    assert_select ".form-actions a[href=?]", bank_transactions_path(category: rent.id, month: month), text: "Never mind"

    patch category_path(rent), params: { activity: month, category: { name: "Rent", plan_type: "amount", amount: "1700" } }
    assert_redirected_to bank_transactions_path(category: rent.id, month: month)
    assert_equal 170_000, rent.reload.amount_cents

    patch category_path(rent), params: { category: { name: "Rent", plan_type: "amount", amount: "1650" } }
    assert_redirected_to plan_path(anchor: "category_#{rent.id}")
  end

  test "the category form says what's left to plan this month" do
    plan = budgets(:smiths).plan
    month = Date.current.strftime("%B")
    get edit_category_path(categories(:rent))
    assert_select ".plan-left", /left to plan in #{month}/
    assert_select ".plan-left strong", ActionController::Base.helpers.number_to_currency(plan.left_to_plan_cents.abs / 100.0, precision: plan.left_to_plan_cents % 100 == 0 ? 0 : 2)
    rent = plan.lines.find { _1.category == categories(:rent) }
    assert_select "form[data-left-to-plan-base-value=?]", (plan.left_to_plan_cents + rent.planned_cents).to_s

    get new_category_path
    assert_select "form[data-left-to-plan-base-value=?]", plan.left_to_plan_cents.to_s
  end

  test "the category form keeps unplanned income apart from planned" do
    budget = budgets(:smiths)
    budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "t-gift", amount_cents: 50_000, status: "sent",
                                     counterparty_name: "Grandma", occurred_at: Time.current, occurred_on: Date.current).file!(as: "income", income_from: :other)
    plan = Budget.find(budget.id).plan
    get new_category_path
    assert_select ".plan-left p", 2
    assert_select ".plan-left p:last-child", /\$450\s+unplanned, just in #{Date.current.strftime("%B")}/
    assert_select "form[data-left-to-plan-base-value=?]", plan.left_of_planned_income_cents.to_s
    assert_select "form[data-left-to-plan-extra-base-value=?]", "45000"
  end

  test "a category's card opens the transactions filed under it" do
    get root_path
    assert_select ".envelope-name[href=?]", bank_transactions_path(month: Date.current.strftime("%Y-%m"), category: categories(:rent).id)

    get bank_transactions_path(category: categories(:rent).id)
    assert_select "h1", "Rent"
    assert_select ".category-summary", /\$1,650 spent of \$1,650 planned/
    assert_select ".item-list .item-card", 1
    assert_select ".item-name", "Oak Street Apartments"

    get bank_transactions_path(category: categories(:groceries).id)
    assert_select ".empty-state", /Nothing filed under Groceries/

    get bank_transactions_path(category: categories(:joneses_payroll).id)
    assert_response :not_found
  end

  test "a month too far off to plan is this month" do
    get root_path(month: "200000-01")
    assert_select "h1", Date.current.strftime("%B %Y")
    get bank_transactions_path(month: "200000-01")
    assert_select "input[type=hidden][name=month][value=?]", Date.current.strftime("%Y-%m")
  end
end
