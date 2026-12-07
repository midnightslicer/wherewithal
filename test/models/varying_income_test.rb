require "test_helper"

# Contract work: income that varies, months set by hand, and lean months
# that fill the plan from the top. (Smiths: Rent $1,650 must-pay, Savings
# 10%, Groceries $800; a $3,000 monthly paycheck.)
class VaryingIncomeTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    @paycheck = income_sources(:paycheck)
    @month = Date.current.beginning_of_month
  end

  def income_in(month, cents)
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "pay-#{SecureRandom.hex(4)}",
                                      amount_cents: cents, status: "sent", counterparty_name: "Client",
                                      occurred_at: month.to_time.change(hour: 12), occurred_on: month, filed_as: "income")
  end

  def line(plan, name) = plan.lines.find { _1.category.name == name }

  test "a steady budget isn't trimmed: planning more than comes in is a shortfall to fix" do
    categories(:groceries).update!(amount: "2000")
    plan = @budget.plan(@month)
    assert_not plan.fits_to_income?
    assert_equal 0, plan.trimmed_cents
    assert_equal 200_000, line(plan, "Groceries").planned_cents
    assert plan.left_to_plan_cents.negative?
  end

  test "income that varies counts on its lean month, and a lean month trims from the bottom" do
    @paycheck.update!(frequency: "varies", amount: "2000")
    plan = @budget.plan(@month)
    assert plan.varies?
    assert_equal 200_000, plan.income_planned_cents
    assert_equal 165_000, line(plan, "Rent").planned_cents   # must-pay first, never trimmed
    assert_equal 20_000, line(plan, "Savings").planned_cents  # 10% of $2,000
    groceries = line(plan, "Groceries")
    assert groceries.trimmed?
    assert_equal [ 15_000, 80_000 ], [ groceries.planned_cents, groceries.wanted_cents ]
    assert_equal 65_000, plan.trimmed_cents
    assert_equal 0, plan.left_to_plan_cents
  end

  test "a lean month never trims a category below what's already spent from it" do
    @paycheck.update!(frequency: "varies", amount: "1700")
    bank_transactions(:kroger).file!(as: "category", category: categories(:groceries))
    plan = @budget.plan(@month)
    assert_equal 12_345, line(plan, "Groceries").planned_cents
    assert_equal 5_000, line(plan, "Savings").planned_cents # the $50 left after rent
    assert_not line(plan, "Groceries").over?
  end

  test "following last month: what came in then, less the other income; the amount until there's a month to go on" do
    @paycheck.update!(frequency: "varies", plans_on: "last_month", amount: "1800")
    assert_equal 180_000, @budget.plan(@month).income_planned_cents # no bank history last month

    income_in(@month.prev_month + 4, 410_000)
    @budget.income_sources.create!(name: "Rental", amount: "500", frequency: "monthly")
    @budget.reload
    plan = @budget.plan(@month)
    assert_equal 360_000, @paycheck.reload.planned_cents_in(@month)
    assert_equal 410_000, plan.income_planned_cents
  end

  test "any month can be set by hand, and that month fits itself to it" do
    @budget.month_incomes.create!(month: @month, amount: "1000")
    plan = @budget.plan(@month)
    assert plan.set_by_hand
    assert_equal [ 100_000, 300_000 ], [ plan.income_planned_cents, plan.income_usual_cents ]
    assert_equal 165_000, line(plan, "Rent").planned_cents # a shortfall, not trimmed
    assert_equal [ 0, 0 ], [ line(plan, "Savings").planned_cents, line(plan, "Groceries").planned_cents ]
    assert_equal 300_000, @budget.plan(@month.next_month).income_planned_cents
  end

  test "more than planned is extra, and history only goes back as far as the bank does" do
    @paycheck.update!(frequency: "varies", amount: "2000")
    income_in(@month, 260_000)
    assert_equal 60_000, @budget.plan(@month).extra_cents

    assert_equal [], @budget.income_history(before: @month)
    income_in(@month.prev_month, 90_000)
    budget = Budget.find(@budget.id)
    assert_equal [ [ @month.prev_month, 90_000 ] ], budget.income_history(before: @month)
    assert_nil budget.income_received_in(@month << 2)
  end

  test "a month the bank only reaches at its very end isn't in the history" do
    @budget.bank_transactions.delete_all
    last_day = @month.prev_month - 1 # the last day of the month before last
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "late", amount_cents: -500,
                                      status: "sent", counterparty_name: "Shop", occurred_at: last_day.to_time, occurred_on: last_day)
    assert_equal [ [ @month.prev_month, 0 ] ], Budget.find(@budget.id).income_history(before: @month)
  end

  test "the assistant can set a month and put it back" do
    toolbox = Assistant::Toolbox.new(@budget, user: users(:member))
    toolbox.call("set_month_income", "amount" => "$4,200")
    assert_equal 420_000, @budget.plan(@month).income_planned_cents
    toolbox.call("set_month_income", {})
    assert_equal 300_000, @budget.plan(@month).income_planned_cents

    result = toolbox.call("save_income", "income_source_id" => @paycheck.id, "name" => "Contract work", "amount" => "2500",
                                         "frequency" => "varies", "plans_on" => "last_month")
    assert_match "it varies, planning on what came in the month before", result[:done]
  end
end
