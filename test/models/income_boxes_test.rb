require "test_helper"

# Dropping income on a box: one for each source, one for other income.
# (Smiths: a $3,000 monthly paycheck; Rent $1,650, Savings 10%, Groceries
# $800. Months in 2030, so nothing from the fixtures lands in them.)
class IncomeBoxesTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    @paycheck = income_sources(:paycheck)
    @side = @budget.income_sources.create!(name: "Side business", amount: "", frequency: "monthly")
    @budget.reload
  end

  def month(name) = Date.parse("#{name} 2030")

  def income(name, cents, from)
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "t-#{SecureRandom.hex(4)}", amount_cents: cents,
                                      status: "sent", counterparty_name: "Payer", occurred_at: (month(name) + 9).noon, occurred_on: month(name) + 9)
           .tap { _1.file!(as: "income", income_from: from) }
  end

  def plan(name) = Budget.find(@budget.id).plan(month(name))
  # [the month's income, Savings' 10%, left to plan]
  def figures(name) = plan(name).then { |p| [ p.income_planned_cents, p.lines.find { _1.category.name == "Savings" }.planned_cents, p.left_to_plan_cents ] }

  test "a source with no amount brings nothing until money comes in, then the month grows by it, percentages too" do
    assert_equal [ 300_000, 30_000, 25_000 ], figures("Mar")
    check = income("Mar", 300_000, @side)
    assert_equal [ 600_000, 60_000, 295_000 ], figures("Mar")
    assert_equal [ 300_000, 30_000, 25_000 ], figures("Apr")
    check.unfile!
    assert_equal [ 300_000, 30_000, 25_000 ], figures("Mar")
    assert_nil check.reload.income_source
  end

  test "other income adds to the month whatever else has come in" do
    income("Mar", 10_000, :other)
    assert_equal [ 310_000, 31_000, 34_000 ], figures("Mar")
    income("Mar", 300_000, @paycheck)
    assert_equal 310_000, plan("Mar").income_planned_cents
  end

  test "a paycheck counts once: the month grows only by what it brings beyond the usual" do
    income("Mar", 200_000, @paycheck)
    assert_equal 300_000, plan("Mar").income_planned_cents
    income("Mar", 150_000, @paycheck)
    assert_equal 350_000, plan("Mar").income_planned_cents
  end

  # [left of the planned income, left of the unplanned]
  def left(name) = plan(name).then { |p| [ p.left_of_planned_income_cents, p.left_of_unplanned_income_cents ] }

  test "unplanned income is kept apart from what can be counted on, percentages taking their share of each" do
    assert_equal [ 25_000, 0 ], left("Mar")
    income("Mar", 300_000, @side)
    income("Mar", 10_000, :other)
    assert_equal [ 25_000, 279_000 ], left("Mar")
    assert_equal 310_000, plan("Mar").unplanned_income_cents
    assert_equal plan("Mar").left_to_plan_cents, left("Mar").sum
    assert_equal [ 25_000, 0 ], left("Apr")
  end

  test "a month set by hand to more has the rest unplanned; to less, it's all planned" do
    @budget.month_incomes.create!(month: month("Mar"), amount_cents: 400_000)
    @budget.month_incomes.create!(month: month("Apr"), amount_cents: 280_000)
    assert_equal [ 25_000, 90_000 ], left("Mar")
    assert_equal [ 280_000, 0 ], plan("Apr").then { [ _1.planned_income_cents, _1.unplanned_income_cents ] }
    assert_equal plan("Apr").left_to_plan_cents, left("Apr").sum
  end

  test "a third biweekly check is in the usual figure already" do
    @paycheck.update!(frequency: "biweekly", amount: "1,200") # $2,600 a month
    3.times { income("Mar", 120_000, @paycheck) }
    assert_equal 260_000, plan("Mar").income_planned_cents
  end

  test "income filed before there were boxes is part of the usual pay" do
    income("Mar", 500_000, nil)
    assert_equal [ 300_000, 500_000, 500_000 ], plan("Mar").then { [ _1.income_planned_cents, _1.income_received_cents, _1.unnamed_income_cents ] }
  end

  test "one that follows last month reads its own, and doesn't count a month's extra twice" do
    @paycheck.update!(frequency: "varies", plans_on: "last_month", amount: "1,000")
    income("Mar", 400_000, @paycheck)
    income("Mar", 50_000, :other)
    income("Mar", 70_000, @side)
    assert_equal 400_000, plan("Apr").income_planned_cents
    income("Apr", 450_000, @paycheck)
    assert_equal 400_000, plan("Apr").income_planned_cents
    assert_equal 450_000, plan("May").income_planned_cents
  end

  test "a month set by hand stays at that" do
    @budget.month_incomes.create!(month: month("Mar"), amount: "3,200")
    income("Mar", 300_000, @side)
    assert_equal 320_000, plan("Mar").income_planned_cents
  end

  test "what a carrying percentage saved in an earlier month follows what came in, and what's unfiled" do
    categories(:savings).update!(plan_month: month("Mar"), carry_over: true)
    travel_to Time.zone.local(2030, 4, 5, 12)
    carried = -> { plan("Apr").lines.find { _1.category.name == "Savings" }.carried_cents }
    check = income("Mar", 300_000, @side)
    assert_equal 60_000, carried.()
    check.unfile!
    assert_equal 30_000, carried.()
  end

  test "one with no amount never makes a lean month" do
    @side.update!(frequency: "varies")
    assert_not Budget.find(@budget.id).plan.varies?
  end

  test "taking a source off keeps what came in from it, and its rule waits" do
    check = income("Mar", 300_000, @side)
    FilingRule.learn(check, by: users(:member))
    @side.take_off!
    assert_equal "Side business", check.reload.filing_label
    assert_equal 600_000, plan("Mar").income_planned_cents
    later = income("Apr", 90_000, nil).tap(&:unfile!)
    assert_equal 0, FilingRule.apply(@budget, [ later ])
  end

  test "a rule sends later ones to the same box" do
    FilingRule.learn(income("Mar", 300_000, @side), by: users(:member))
    later = income("Apr", 90_000, nil).tap(&:unfile!)
    assert_equal 1, FilingRule.apply(@budget, [ later ])
    assert_equal @side, later.reload.income_source
  end

  test "filing it anywhere else forgets the box, and another budget's income is refused" do
    check = income("Mar", 300_000, :other)
    check.file!(as: "category", category: categories(:groceries))
    assert_not check.reload.other_income
    foreign = budgets(:joneses).income_sources.create!(name: "Theirs", amount: "5", frequency: "monthly")
    assert_raises(ActiveRecord::RecordInvalid) { check.file!(as: "income", income_from: foreign) }
  end
end
