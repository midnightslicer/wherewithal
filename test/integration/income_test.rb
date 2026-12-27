require "test_helper"

class IncomeTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:member)
    @month = Date.current.beginning_of_month
    @key = @month.strftime("%Y-%m")
  end

  test "adding income that varies, planned on the month before" do
    get new_income_source_path
    assert_select "select#income_source_frequency option[value=varies]", /It varies/
    assert_select ".income-varies[hidden] input[type=radio][value=last_month]"

    post income_sources_path, params: { income_source: { name: "Contract work", frequency: "varies", plans_on: "last_month", amount: "2,500" } }
    assert_redirected_to plan_path
    assert_equal "Added Contract work: $2,500 this month, from what came in last month.", flash[:notice]
    follow_redirect!
    assert_select ".item-meta", /It varies · plans on what came in the month before/
    assert_select ".form-hint", /lean month fills the plan from the top/
  end

  test "with nothing filed as income yet, the history says so instead of drawing empty bars" do
    budget = budgets(:smiths)
    budget.bank_transactions.where(filed_as: "income").update_all(filed_as: nil)
    budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "old", amount_cents: -500, status: "sent",
                                     counterparty_name: "Shop", occurred_at: 2.months.ago, occurred_on: 2.months.ago.to_date.beginning_of_month)
    get new_income_source_path
    assert_select ".income-bars", 0
    assert_select ".income-history .form-hint", /Nothing has been filed as Income yet/
  end

  test "a category's lesser choices are folded away until one is on" do
    get edit_category_path(categories(:groceries))
    assert_select "details.more-choices:not([open]) input[type=checkbox]", 3
    categories(:groceries).update!(carry_over: true)
    get edit_category_path(categories(:groceries))
    assert_select "details.more-choices[open]"
  end

  test "the Month page's plus adds a category and comes back to that month" do
    get root_path
    assert_select ".envelopes a.add-category-inline[href=?]", new_category_path(back: @key)
    get new_category_path(back: @key)
    assert_select "input[type=hidden][name=back][value=?]", @key
    assert_select "a[href=?]", root_path(month: @key), text: "Never mind"
    post categories_path, params: { back: @key, category: { name: "Haircuts", plan_type: "amount", amount: "40" } }
    assert_redirected_to root_path(month: @key)

    post categories_path, params: { back: "https://elsewhere.example", category: { name: "Books", plan_type: "amount", amount: "20" } }
    assert_redirected_to plan_path(anchor: "category_#{Category.find_by!(name: 'Books').id}")
  end

  test "setting a month's income by hand, and putting it back" do
    get edit_month_income_path(@key)
    assert_response :success
    assert_select "h1", "Income for #{@month.strftime('%B %Y')}"

    patch month_income_path(@key), params: { month_income: { amount: "lots" } }
    assert_response :unprocessable_content

    patch month_income_path(@key), params: { month_income: { amount: "$1,000" } }
    assert_redirected_to root_path(month: @key)
    assert_equal "#{@month.strftime('%B')} now plans on $1,000.", flash[:notice]
    follow_redirect!
    assert_select ".month-totals .total small", /set for #{@month.strftime('%B')}/
    assert_select ".income-lean", /Groceries and Savings are trimmed/

    delete month_income_path(@key)
    assert_equal "#{@month.strftime('%B')} is back to the usual $3,000.", flash[:notice]
    assert_empty budgets(:smiths).month_incomes

    get edit_month_income_path("1990-01")
    assert_response :not_found
  end

  test "when varying income brings more than planned, one tap plans on it" do
    income_sources(:paycheck).update!(frequency: "varies", amount: "2000")
    bank_transactions(:kroger).update!(amount_cents: 250_000, counterparty_name: "Client", filed_as: "income")
    get root_path
    assert_select ".income-extra", /\$500 more/
    assert_select ".income-extra form[action='#{month_income_path(@key)}'] input[name='month_income[amount]'][value='2500']"
  end
end
