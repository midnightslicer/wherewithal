require "test_helper"

# A percentage rounded up to the next $5. (Smiths: $3,000 a month; Savings 10%.)
class RoundUpTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:member)
    @budget = budgets(:smiths)
    @savings = categories(:savings)
  end

  def share(income_cents) = @savings.planned_cents(income_cents)

  test "the share goes up to the next $5, and stays put when it's already there" do
    assert_equal 30_001, share(300_010)
    @savings.round_up = true
    assert_equal 30_500, share(300_010)
    assert_equal 30_000, share(300_000)
    assert_equal 0, share(0)
  end

  test "ticked on the form, the month plans the rounded share" do
    get edit_category_path(@savings)
    assert_select "input[type=checkbox][name='category[round_up]']:not([checked])"
    patch category_path(@savings), params: { category: { percent: "10.01", round_up: "1" } }
    plan = Budget.find(@budget.id).plan
    assert_equal 30_500, plan.lines.find { _1.category == @savings }.planned_cents
    get plan_path
    assert_match "10.01% of income, rounded up to $5", response.body
  end

  test "earlier months that carry over use the rounded share too" do
    month = Date.new(2030, 3, 1)
    @savings.update!(plan_month: month, percent: "10.01", round_up: true, carry_over: true)
    travel_to Time.zone.local(2030, 4, 5, 12)
    line = Budget.find(@budget.id).plan(month.next_month).lines.find { _1.category == @savings }
    assert_equal [ 30_500, 30_500 ], [ line.carried_cents, line.planned_cents ]
  end

  test "only a percentage keeps it" do
    @savings.update!(round_up: true)
    @savings.update!(plan_type: "amount", amount: "101")
    assert_not @savings.reload.round_up?
    assert_equal 10_100, share(300_000)
  end

  test "the API sets it and says so" do
    key = @budget.api_keys.create!(user: users(:member), name: "Hermes", can_change: true)
    patch "/api/v1/categories/#{@savings.id}", params: { round_up: true }, headers: { "Authorization" => "Bearer #{key.token}" }, as: :json
    assert_response :success
    assert_equal [ true, "10% of income, rounded up to $5" ], response.parsed_body["category"].values_at("round_up", "plan")
  end
end
