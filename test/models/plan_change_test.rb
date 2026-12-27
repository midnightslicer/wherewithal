require "test_helper"

# The plan by month: changes go forward, never back, and a month can have
# its own. (Smiths: $3,000 a month; Rent $1,650, Savings 10%, Groceries $800,
# since 2020. It's December 2030.)
class PlanChangeTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2030, 12, 10, 12)
    @budget = budgets(:smiths)
    @groceries = categories(:groceries)
  end

  NOV, DEC, JAN, APR, MAY = [ [ 2030, 11 ], [ 2030, 12 ], [ 2031, 1 ], [ 2031, 4 ], [ 2031, 5 ] ].map { |year, month| Date.new(year, month) }
  MONTHS = [ NOV, DEC, JAN, APR, MAY ].freeze

  # What a category is planned at in each of those months, in dollars (nil:
  # not in the plan).
  def across(name)
    MONTHS.map { |month| @budget.plan(month).lines.find { _1.category.name == name && _1.in_plan? }&.planned_cents&./(100) }
  end

  def change(item, month, applies = nil, **attributes)
    item.class.find(item.id).tap { _1.update!(plan_month: month, applies: applies, **attributes) }
  end

  def add(name, month, applies = nil, **attributes)
    @budget.category_to_add(name, month).tap { _1.update!(name: name, applies: applies, **attributes) }
  end

  def take_off(item, month, applies = nil)
    item.class.find(item.id).tap { |it| it.plan_month = month; it.applies = applies }.take_off!
  end

  test "a change goes forward from its month and never back" do
    change(@groceries, DEC, amount: "900")
    assert_equal [ 800, 900, 900, 900, 900 ], across("Groceries")
  end

  test "a month planned on its own stays on its own, and still gets what's added to the plan" do
    change(@groceries, APR, "only", amount: "2000")
    assert_equal [ 800, 800, 800, 2000, 800 ], across("Groceries")
    add("Gym", JAN, amount: "40")
    assert_equal [ nil, nil, 40, 40, 40 ], across("Gym")
    change(@groceries, JAN, amount: "850")
    assert_equal [ 800, 800, 850, 2000, 850 ], across("Groceries")
  end

  test "taking something off never takes it out of the past, or what was spent" do
    spent = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "dec", amount_cents: -5_000, status: "sent",
                                              counterparty_name: "Kroger", occurred_at: DEC + 3, occurred_on: DEC + 3)
    spent.file!(as: "category", category: @groceries)
    before = @budget.plan(NOV).then { [ _1.planned_cents, _1.left_to_plan_cents ] }
    take_off(@groceries, DEC)
    assert_equal [ 800, nil, nil, nil, nil ], across("Groceries")
    assert_equal before, @budget.plan(NOV).then { [ _1.planned_cents, _1.left_to_plan_cents ] }
    assert_equal [ 5_000, 0 ], @budget.plan(DEC).unplanned.sole.then { [ _1.spent_cents, _1.planned_cents ] }
    assert_equal "Groceries", spent.reload.filing_label
  end

  test "left out of one month, it's back the next" do
    take_off(@groceries, JAN, "only")
    assert_equal [ 800, 800, nil, 800, 800 ], across("Groceries")
  end

  test "Christmas: a bigger month, then back to normal; and the same Gifts next time" do
    gifts = add("Gifts", DEC, "only", amount: "500")
    assert_equal [ nil, 500, nil, nil, nil ], across("Gifts")
    again = add("gifts", APR, "only", amount: "80")
    assert_equal gifts, again
    assert_equal [ nil, 500, nil, 80, nil ], across("gifts")
    assert_raises(ActiveRecord::RecordInvalid) { add("Gifts", DEC, amount: "1") }
  end

  test "a big job in April, planned four months ahead, stays in April" do
    job = @budget.income_sources.create!(name: "Big job", amount: "9000", frequency: "monthly", plan_month: APR, applies: "only")
    assert_equal [ 300_000, 300_000, 300_000, 1_200_000, 300_000 ], MONTHS.map { @budget.plan(_1).income_planned_cents }
    assert_equal [ 300, 300, 300, 1200, 300 ], across("Savings")
    job.plan_changes.sole.undo!
    assert_not IncomeSource.exists?(job.id)
  end

  test "a raise leaves earlier months at the old pay" do
    change(income_sources(:paycheck), DEC, amount: "3500")
    assert_equal [ 300_000, 350_000, 350_000, 350_000, 350_000 ], MONTHS.map { @budget.plan(_1).income_planned_cents }
  end

  test "undoing goes back to what it was, and one undone addition is gone" do
    change(@groceries, DEC, amount: "900")
    change(@groceries, DEC, amount: "950") # twice in a month is one change
    change(@groceries, APR, "only", amount: "10")
    @groceries.plan_changes.find_by!(month: DEC).undo!
    assert_equal [ 800, 800, 800, 10, 800 ], across("Groceries")

    take_off(@groceries, JAN)
    assert_equal [ 800, 800, nil, nil, nil ], across("Groceries")
    @groceries.plan_changes.find_by!(month: JAN).undo!
    assert_equal [ 800 ] * 5, across("Groceries")

    gym = add("Gym", DEC, amount: "40")
    change(gym, APR, amount: "50")
    gym.plan_changes.find_by!(month: DEC).undo!
    assert_not Category.exists?(gym.id)
  end

  test "changing it back by hand isn't a change" do
    change(@groceries, APR, "only", amount: "900")
    change(@groceries, APR, amount: "800", applies: "only")
    change(@groceries, DEC, amount: "900")
    change(@groceries, DEC, amount: "800")
    assert_empty @budget.timeline.own_changes(APR) + @budget.timeline.onward_changes(DEC)
  end

  test "saying from April on turns April's own into the plan's" do
    change(@groceries, APR, "only", amount: "900")
    change(@groceries, APR, "on")
    assert_equal [ 800, 800, 800, 900, 900 ], across("Groceries")
    assert_empty @budget.timeline.own_changes(APR)
  end

  test "renaming is the same everywhere and changes no month" do
    change(@groceries, DEC, name: "Food")
    assert_equal [ 800 ] * 5, across("Food")
    assert_empty @budget.timeline.onward_changes(DEC)
  end

  test "changes to a month that's over stand; the first month is the plan being made" do
    change(@groceries, NOV, amount: "700")
    assert_not @groceries.plan_changes.find_by!(month: NOV).undoable?
    fresh = Budget.create!(name: "New")
    fresh.categories.create!(name: "Rent", amount: "5")
    assert_empty fresh.timeline.onward_changes(DEC)
  end
end
