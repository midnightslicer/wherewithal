require "test_helper"

# The category form's three kinds (a set amount, a percent, a bill every few
# months), carrying over what's left, and how the Plan, Month and Activity
# pages word money that carried in.
class CarriedCategoriesTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:member)
    @budget = budgets(:smiths)
    @month = Date.current.beginning_of_month
  end

  def spend(category, on, cents)
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "t-#{SecureRandom.hex(4)}",
                                      amount_cents: -cents, status: "sent", counterparty_name: "Payee",
                                      occurred_at: on.to_time.change(hour: 12), occurred_on: on)
          .tap { _1.file!(as: "category", category: category) }
  end

  test "the form offers all three kinds, the bill's months to choose from, and carrying over" do
    get new_category_path(bill: 1)
    assert_select ".plan-type .segment", 3
    assert_select "input#category_plan_type_bill[checked]"
    assert_select "label[for=category_amount] .plan-bill-label", "How much is the bill"
    assert_select "select#category_every_months option", text: "Once a year"
    assert_select "select#category_due_month option[value=?]", @month.strftime("%Y-%m"), text: @month.strftime("%B %Y")
    assert_select "select#category_due_month option[value=?]", (@month >> 12).strftime("%Y-%m")
    assert_select "input#category_set_aside"
    assert_select ".plan-carry input#category_carry_over"
  end

  test "adding a bill every few months" do
    due = @month >> 2
    post categories_path, params: { category: { name: "Car insurance", plan_type: "bill", amount: "$900", every_months: "6",
                                                due_month: due.strftime("%Y-%m"), set_aside: "300" } }
    car = @budget.categories.find_by!(name: "Car insurance")
    assert_equal [ 90_000, 6, due, 30_000, @month ], [ car.amount_cents, car.every_months, car.due_on, car.set_aside_cents, car.carries_from ]
    assert_equal "Added Car insurance: $900 every 6 months.", flash[:notice]

    follow_redirect!
    assert_select "##{dom_id(car)} .item-meta", "$900 every 6 months · due #{due.strftime('%B')} · $300 set aside"
    assert_select "##{dom_id(car)} .amount", "$200" # ($900 - $300) over three months

    get root_path
    assert_select "##{dom_id(car)} .envelope-left", "$500 set aside"
    assert_select "##{dom_id(car)} small", "$200 this month · $900 due in #{due.strftime('%B')}"
  end

  test "a bill needs its amount, how often and when, said plainly; nothing is added without them" do
    assert_no_difference -> { Category.count } do
      post categories_path, params: { category: { name: "Car insurance", plan_type: "bill", amount: "", every_months: "", due_month: "" } }
    end
    assert_response :unprocessable_content
    assert_select ".flash-alert li", "How much is the bill? Put in more than $0"
    assert_select ".flash-alert li", "How often does the bill come? Choose one"
    assert_select ".flash-alert li", "When is the bill next due? Choose a month"

    post categories_path, params: { category: { name: "Car insurance", plan_type: "bill", amount: "900", every_months: "6",
                                                due_month: @month.strftime("%Y-%m"), set_aside: "lots" } }
    assert_response :unprocessable_content
    assert_select ".flash-alert li", /Already set aside isn't an amount we can read/
  end

  test "changing a bill shows what's set aside so far and preselects its next due month" do
    car = @budget.categories.create!(name: "Car insurance", plan_type: "bill", amount: "900", every_months: 6,
                                     due_on: @month << 5, carries_from: @month << 4)
    get edit_category_path(car)
    assert_select "select#category_due_month option[selected][value=?]", (@month >> 1).strftime("%Y-%m")
    assert_select "input#category_set_aside", 0
    assert_select ".plan-bill .form-hint", /Set aside so far: \$750/

    patch category_path(car), params: { category: { name: "Car insurance", plan_type: "bill", amount: "1200", every_months: "12",
                                                    due_month: (@month >> 1).strftime("%Y-%m") } }
    assert_equal "Saved Car insurance: $1,200 once a year.", flash[:notice]
    assert_equal [ 120_000, 12, @month << 4 ], [ car.reload.amount_cents, car.every_months, car.carries_from ]
  end

  test "a set amount that carries over: ticked, then the pages say what carried" do
    post categories_path, params: { category: { name: "Dylan's Fun Money", plan_type: "amount", amount: "100", carry_over: "1" } }
    fun = @budget.categories.find_by!(name: "Dylan's Fun Money")
    assert_equal "Added Dylan's Fun Money: $100 a month, what's left carries over.", flash[:notice]
    assert_equal @month, fun.carries_from

    fun.update!(carries_from: @month.prev_month)
    spend(fun, @month.prev_month, 5_000)
    get plan_path
    assert_select "##{dom_id(fun)} .item-meta", "$50 carried from last month"

    get root_path
    assert_select "##{dom_id(fun)} .envelope-left", "$150 left"
    assert_select "##{dom_id(fun)} small", "$100 this month + $50 carried"
    assert_select ".file-sheet .sheet-zone[data-category-id=?] small", fun.id.to_s, "$150 left"

    get bank_transactions_path(category: fun.id)
    assert_select ".category-summary p", /\$0 spent of \$150 · \$150 left/
    assert_select ".category-summary small", "$100 this month + $50 carried"
  end

  test "a percent can carry over too, and unticking it stops carrying" do
    savings = categories(:savings)
    patch category_path(savings), params: { category: { name: "Savings", plan_type: "percent", percent: "10", carry_over: "1" } }
    assert_equal "Saved Savings: 10% of income, what's left carries over.", flash[:notice]
    assert_equal @month, savings.reload.carries_from

    patch category_path(savings), params: { category: { name: "Savings", plan_type: "percent", percent: "10", carry_over: "0" } }
    assert_nil savings.reload.carries_from
    assert_not savings.carry_over?
  end

  test "overspending shows as less next month" do
    fun = @budget.categories.create!(name: "Jackie's Fun Money", plan_type: "amount", amount: "100", carry_over: true,
                                     carries_from: @month.prev_month)
    spend(fun, @month.prev_month, 13_000)
    get plan_path
    assert_select "##{dom_id(fun)} .item-meta", "$30 overspent last month"
    get root_path
    assert_select "##{dom_id(fun)} .envelope-left", "$70 left"
    assert_select "##{dom_id(fun)} small", "$100 this month − $30 overspent before"
  end

  test "a bill paid from what's set aside isn't over" do
    car = @budget.categories.create!(name: "Car insurance", plan_type: "bill", amount: "900", every_months: 6,
                                     due_on: @month, carries_from: @month << 5)
    spend(car, @month, 90_000)
    get root_path
    assert_select "##{dom_id(car)}.is-over-plan", 0
    assert_select "##{dom_id(car)} .envelope-left", "$0 set aside"
    assert_select "##{dom_id(car)} small", "$150 this month · $900 due this month"
  end
end
