require "test_helper"

# Planning by month on the pages and the API: one checkbox, "Just for April",
# and putting things back. (It's December 2030; see PlanChangeTest.)
class PlanMonthsTest < ActionDispatch::IntegrationTest
  setup do
    travel_to Time.zone.local(2030, 12, 10, 12)
    sign_in users(:member)
    @budget = budgets(:smiths)
    @groceries = categories(:groceries)
  end

  def groceries(year, month) = @budget.plan(Date.new(year, month)).lines.find { _1.category == @groceries && _1.in_plan? }&.planned_cents

  test "this month's changes go forward; the checkbox keeps one to this month" do
    get edit_category_path(@groceries)
    assert_select "input[type=checkbox][name=applies][value=only]:not([checked])"
    patch category_path(@groceries), params: { month: "2030-12", applies: "on", category: { amount: "900" } }
    assert_redirected_to plan_path(anchor: "category_#{@groceries.id}")
    assert_equal "Saved Groceries: $900 a month.", flash[:notice]
    assert_equal [ 80_000, 90_000, 90_000 ], [ groceries(2030, 11), groceries(2030, 12), groceries(2031, 4) ]

    patch category_path(@groceries), params: { month: "2030-12", applies: "only", category: { amount: "1000" } }
    assert_equal "Saved Groceries: $1,000 a month, just for December.", flash[:notice]
    assert_equal [ 100_000, 90_000 ], [ groceries(2030, 12), groceries(2031, 1) ]
    get edit_category_path(@groceries)
    assert_select "input[type=checkbox][name=applies][checked]"
  end

  test "a month to come starts as the plan and changes by itself, and goes back" do
    get root_path
    assert_select ".month-nav a[href=?]", plan_path(month: "2031-01")
    assert_select ".month-nav a[href=?] > span + svg", plan_path(month: "2031-01") # January >
    get plan_path(month: "2031-04")
    assert_select ".plan-ahead", /April 2031 follows the plan/
    assert_select "a[href=?]", edit_category_path(@groceries, month: "2031-04")
    get edit_category_path(@groceries, month: "2031-04")
    assert_select "input[type=checkbox][name=applies][checked]"
    patch category_path(@groceries), params: { month: "2031-04", applies: "only", category: { amount: "2000" } }
    post income_sources_path, params: { month: "2031-04", applies: "only", income_source: { name: "Big job", amount: "9000", frequency: "monthly" } }
    assert_redirected_to plan_path(month: "2031-04")
    patch month_income_path("2031-04"), params: { month_income: { amount: "15000" } }
    assert_redirected_to plan_path(month: "2031-04")
    follow_redirect!
    assert_select ".plan-own", /Groceries, Big job, and its income/
    assert_select "#category_#{@groceries.id} .status-chip", "Just April"
    assert_equal 80_000, groceries(2031, 5)

    delete plan_changes_path(month: "2031-04")
    assert_equal "April 2031 is back to the plan.", flash[:notice]
    assert_equal [ 80_000, 300_000 ], [ groceries(2031, 4), @budget.plan(Date.new(2031, 4)).income_planned_cents ]
    assert_not @budget.income_sources.exists?(name: "Big job")
  end

  test "a month that's over changes only itself, whatever is sent" do
    get edit_category_path(@groceries, month: "2030-11")
    assert_select "input[name=applies]", 0
    patch category_path(@groceries), params: { month: "2030-11", applies: "on", category: { amount: "5" } }
    assert_equal [ 80_000, 500, 80_000 ], [ groceries(2030, 10), groceries(2030, 11), groceries(2030, 12) ]
  end

  test "taking one off, seeing it in the changes, and undoing it" do
    delete category_path(@groceries), params: { month: "2030-12" }
    assert_equal "Took Groceries off the plan.", flash[:notice]
    assert_equal [ 80_000, nil ], [ groceries(2030, 11), groceries(2030, 12) ]
    follow_redirect!
    assert_select ".plan-changes .item-name", "Groceries"
    assert_select ".plan-changes .item-meta", /Not in the plan/
    delete plan_change_path(@groceries.plan_changes.find_by!(month: Date.new(2030, 12)))
    assert_equal 80_000, groceries(2030, 12)
  end

  test "adding one by a name used before brings it back, with only what's typed" do
    @groceries.update!(essential: true)
    @groceries.take_off!
    post categories_path, params: { month: "2031-01", applies: "on", category: { name: "groceries", plan_type: "amount", amount: "50" } }
    assert_equal "Added groceries: $50 a month, from January 2031 on.", flash[:notice]
    assert_equal [ 80_000, nil, 5_000 ], [ groceries(2030, 11), groceries(2030, 12), groceries(2031, 1) ]
    assert_empty @budget.plan(Date.new(2031, 1)).must_pay.select { _1.category == @groceries }
  end

  test "other budgets' changes, months over and junk months are 404s" do
    theirs = budgets(:joneses).categories.create!(name: "Theirs", amount: "5")
    delete plan_change_path(theirs.plan_changes.sole)
    assert_response :not_found
    delete plan_change_path(@groceries.plan_changes.sole)
    assert_response :not_found
    [ "1990-01", "2099-01", "soon" ].each do |month|
      get plan_path(month: month)
      assert_response :not_found
    end
  end

  test "the menus for filing have what was in the plan then, or is now" do
    @groceries.take_off!
    bank_transactions(:kroger).update!(occurred_on: Date.new(2030, 11, 5))
    get bank_transaction_path(bank_transactions(:kroger))
    assert_select "option[value='category-#{@groceries.id}']"
    bank_transactions(:kroger).update!(occurred_on: Date.new(2030, 12, 5))
    get bank_transaction_path(bank_transactions(:kroger))
    assert_select "option[value='category-#{@groceries.id}']", 0
  end

  test "the API does the same, and says what a month changes" do
    auth = { "Authorization" => "Bearer #{@budget.api_keys.create!(user: users(:member), name: 'Hermes', can_change: true).token}" }
    send_json = ->(verb, path, body = {}) { public_send(verb, "/api/v1/#{path}", params: body, headers: auth, as: :json); response.parsed_body }

    body = send_json.(:patch, "categories/#{@groceries.id}", { month: "2031-04", amount: "2000" })
    assert_equal "Saved Groceries: $2,000 a month, just for April 2031.", body["message"]
    send_json.(:patch, "categories/#{@groceries.id}", { amount: "900" })
    assert_equal [ 80_000, 90_000, 200_000, 90_000 ], [ groceries(2030, 11), groceries(2030, 12), groceries(2031, 4), groceries(2031, 5) ]
    send_json.(:patch, "categories/#{@groceries.id}", { month: "2030-11", applies: "on", amount: "1" })
    assert_response :unprocessable_content

    changes = send_json.(:get, "months/2031-04")["changes"]
    assert_equal [ [ "only", "$2,000 a month", "$900 a month" ], [ "on", "$900 a month", "$800 a month" ] ], changes.map { _1.values_at("applies", "plan", "was") }
    send_json.(:delete, "plan_changes/#{changes.last['id']}")
    assert_equal 80_000, groceries(2031, 5)
    send_json.(:delete, "months/2031-04/changes")
    assert_equal 80_000, groceries(2031, 4)
  end
end
