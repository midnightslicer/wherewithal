require "test_helper"

# Money that carries from month to month: bills every few months (a share
# saved each month, drawn down when the bill is paid) and categories that
# carry over what's left. (Smiths: Rent $1,650 must-pay, Savings 10%,
# Groceries $800; a $3,000 monthly paycheck. Months in 2030, so nothing
# from the fixtures lands in them, seen from 2031, when they're over.)
class CarriedBalancesTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    travel_to Time.zone.local(2031, 6, 15, 12)
  end

  def month(name) = Date.parse("#{name} 2030")

  def insurance(bill: "900", every: 6, due: "Jun", from: "Jan", set_aside: nil, **extra)
    @budget.categories.create!(name: "Car insurance", plan_type: "bill", amount: bill, every_months: every,
                               due_on: month(due), carries_from: month(from), plan_month: month(from), set_aside: set_aside, **extra)
  end

  def fun_money(from: "Jan", **extra)
    @budget.categories.create!(name: "Dylan's Fun Money", plan_type: "amount", amount: "100", carry_over: true,
                               carries_from: month(from), plan_month: month(from), **extra)
  end

  def spend(category, on, cents)
    on = on.is_a?(Date) ? on : month(on) + 9
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "t-#{SecureRandom.hex(4)}",
                                      amount_cents: -cents, status: "sent", counterparty_name: "Payee",
                                      occurred_at: on.to_time.change(hour: 12), occurred_on: on)
          .tap { _1.file!(as: "category", category: category) }
  end

  def line(category, name) = @budget.plan(month(name)).lines.find { _1.category == category }

  # [carried in, this month's share, due month] for one month.
  def bill_month(category, name)
    l = line(category, name)
    [ l.carried_cents / 100, l.planned_cents / 100, l.due_on&.strftime("%b") ]
  end

  # ----- Bills every few months -----

  test "$900 every 6 months asks $150 a month, and paying it on time draws the savings down" do
    car = insurance
    assert_equal [ 0, 150, "Jun" ], bill_month(car, "Jan")
    assert_equal [ 600, 150, "Jun" ], bill_month(car, "May")
    spend(car, "Jun", 90_000)
    june = line(car, "Jun")
    assert_equal [ 75_000, 15_000, 0 ], [ june.carried_cents, june.planned_cents, june.left_cents ]
    assert_not june.over?
    assert_equal [ 0, 150, "Dec" ], bill_month(car, "Jul")
    assert_equal [ 750, 150, "Dec" ], bill_month(car, "Dec")
  end

  test "starting late asks for more until the due month, then the usual share" do
    car = insurance(from: "May")
    assert_equal [ 0, 450, "Jun" ], bill_month(car, "May")
    assert_equal [ 450, 450, "Jun" ], bill_month(car, "Jun")
    spend(car, "Jun", 90_000)
    assert_equal [ 0, 150, "Dec" ], bill_month(car, "Jul")
  end

  test "money already set aside counts, and shares round up to whole dollars, and come to exactly the bill" do
    car = insurance(from: "Apr", set_aside: "$300")
    assert_equal [ 300, 200, "Jun" ], bill_month(car, "Apr")

    yearly = @budget.categories.create!(name: "Domain", plan_type: "bill", amount: "100", every_months: 12,
                                        due_on: month("Dec"), plan_month: month("Jan"))
    assert_equal 900, line(yearly, "Jan").planned_cents # $8.33 rounds up to $9
    assert_equal 10_000, line(yearly, "Dec").left_cents # exactly the bill by the due month
  end

  test "a month before the bill was added doesn't have it" do
    car = insurance(from: "Apr")
    assert_nil line(car, "Feb")
  end

  test "paid a month early: the savings dip below nothing and the next six months make it up" do
    car = insurance
    spend(car, "May", 90_000)
    may = line(car, "May")
    assert_equal [ 60_000, 15_000, -15_000 ], [ may.carried_cents, may.planned_cents, may.left_cents ]
    assert may.over?
    assert_equal [ -150, 150, "Dec" ], bill_month(car, "Jun") # June's bill is paid: saving for December
    assert_equal [ 0, 150, "Dec" ], bill_month(car, "Jul")
  end

  test "paid a month late: June's money waits for it, and the next bill is saved for as usual" do
    car = insurance
    assert_equal [ 900, 150, "Jun" ], bill_month(car, "Jul") # still waiting on June's bill
    spend(car, "Jul", 90_000)
    assert_equal 15_000, line(car, "Jul").left_cents
    assert_equal [ 150, 150, "Dec" ], bill_month(car, "Aug")
    assert_equal [ 750, 150, "Dec" ], bill_month(car, "Dec")
  end

  test "paid twice: the extra is made up over the next cycle" do
    car = insurance
    spend(car, "Jun", 90_000)
    spend(car, "Jul", 90_000)
    assert_equal [ 0, 150, "Dec" ], bill_month(car, "Jul")
    assert_equal [ -750, 330, "Dec" ], bill_month(car, "Aug") # $1,650 over five months
  end

  test "a bill that never comes: its money counts toward the next one" do
    car = insurance
    assert_equal [ 1050, 150, "Jun" ], bill_month(car, "Aug")
    assert_equal [ 1350, 0, "Dec" ], bill_month(car, "Oct") # nearer December now: already more than enough
    spend(car, "Dec", 90_000)
    next_year = @budget.plan(Date.new(2031, 1)).lines.find { _1.category == car }
    assert_equal [ 45_000, 7_500 ], [ next_year.carried_cents, next_year.planned_cents ]
  end

  test "a cheaper bill leaves the difference toward the next; a dearer one is made up" do
    car = insurance
    spend(car, "Jun", 88_000)
    assert_equal 20, bill_month(car, "Jul").first
    assert_equal 14_700, line(car, "Jul").planned_cents # ($900 - $20) / 6, rounded up

    other = insurance(bill: "900", due: "Jun", name: "Home insurance")
    spend(other, "Jun", 95_000)
    assert_equal [ -50, 159, "Dec" ], bill_month(other, "Jul")
  end

  test "a dearer bill asks more from then on; what earlier months put away stands" do
    car = insurance
    car.update!(plan_month: month("Apr"), amount: "1200")
    assert_equal [ 300, 150, "Jun" ], bill_month(car, "Mar")
    assert_equal [ 450, 250, "Jun" ], bill_month(car, "Apr") # $750 to go over three months
    assert_equal [ 700, 250, "Jun" ], bill_month(car, "May")
  end

  test "a month a bill is left out of puts nothing away, and the rest make it up" do
    car = insurance
    car.plan_month = month("Mar")
    car.applies = "only"
    car.take_off!
    assert_nil line(car, "Mar")
    assert_equal [ 300, 200, "Jun" ], bill_month(car, "Apr")
  end

  test "due months recur from any one of them" do
    car = insurance(every: 3, due: "Feb")
    assert_equal [ month("Feb"), month("May"), month("May"), month("Aug") ],
                 [ car.next_due(month("Jan")), car.next_due(month("Mar")), car.next_due(month("May")), car.nearest_due(month("Jul")) ]
    assert_equal month("May"), car.nearest_due(month("Jun")) # a month either way: the earlier
  end

  # ----- Carrying over what's left -----

  test "fun money carries what isn't spent: $100 a month, spend $50, next month has $150" do
    fun = fun_money
    spend(fun, "Jan", 5_000)
    feb = line(fun, "Feb")
    assert_equal [ 5_000, 10_000, 15_000 ], [ feb.carried_cents, feb.planned_cents, feb.left_cents ]
    assert_equal 25_000, line(fun, "Mar").left_cents
  end

  test "overspending carries too: next month has less" do
    fun = fun_money
    spend(fun, "Jan", 13_000)
    assert line(fun, "Jan").over?
    feb = line(fun, "Feb")
    assert_equal [ -3_000, 7_000 ], [ feb.carried_cents, feb.left_cents ]
    assert_not feb.over?
    spend(fun, "Feb", 8_000)
    assert line(fun, "Feb").over?
  end

  test "a percentage carries each month's share of that month's income" do
    savings = categories(:savings)
    savings.update!(plan_month: month("Jan"), carry_over: true)
    @budget.month_incomes.create!(month: month("Jan"), amount: "2000")
    @budget.month_incomes.create!(month: month("Feb"), amount: "4000")
    spend(savings, "Feb", 10_000)
    march = line(savings, "Mar")
    assert_equal [ 20_000 + 40_000 - 10_000, 30_000 ], [ march.carried_cents, march.planned_cents ]
  end

  test "carrying starts the month it's turned on, and stops when it's turned off" do
    groceries = categories(:groceries)
    spend(groceries, Date.current.beginning_of_month.prev_month + 3, 10_000)
    groceries.update!(carry_over: true)
    assert_equal Date.current.beginning_of_month, groceries.carries_from
    assert_equal 0, @budget.plan.lines.find { _1.category == groceries }.carried_cents # last month doesn't count
    next_month = -> { @budget.plan(Date.new(2031, 7)).lines.find { _1.category == groceries }.carried_cents }
    assert_equal 0, next_month.() # this month isn't over: it's expected to be spent
    spend(groceries, Date.current, 90_000)
    assert_equal(-10_000, next_month.())
    travel_to Time.zone.local(2031, 7, 2, 12)
    spend(groceries, Date.new(2031, 6, 20), -30_000)
    assert_equal 20_000, next_month.()
    travel_to Time.zone.local(2031, 6, 15, 12)

    groceries.update!(carry_over: false)
    assert_nil groceries.carries_from
    @budget.reload
    assert_equal 0, @budget.plan(Date.current.next_month).lines.find { _1.category == groceries }.carried_cents
  end

  test "turned on mid-year, only the months since count" do
    fun = @budget.categories.create!(name: "Jackie's Fun Money", plan_type: "amount", amount: "100", plan_month: month("Jan"))
    spend(fun, "Jan", 10_000)
    fun.update!(carry_over: true, carries_from: month("Mar"))
    spend(fun, "Mar", 2_500)
    assert_equal 0, line(fun, "Mar").carried_cents
    assert_equal 7_500, line(fun, "Apr").carried_cents
    assert_equal 0, line(fun, "Feb").carried_cents
  end

  test "looking ahead, each month is expected to go to plan: its bill paid, its money spent" do
    travel_to Time.zone.local(2030, 2, 10, 12)
    car, fun = insurance, fun_money
    spend(fun, "Jan", 4_000)
    assert_equal [ 750, 150, "Jun" ], bill_month(car, "Jun")
    assert_equal [ 0, 150, "Dec" ], bill_month(car, "Jul")
    assert_equal [ 6_000, 6_000 ], [ line(fun, "Feb"), line(fun, "May") ].map(&:carried_cents)
  end

  # ----- With the rest of the plan -----

  test "left to plan counts this month's shares, not what carried in" do
    fun = fun_money
    car = insurance
    plan = @budget.plan(month("Mar"))
    assert_equal 300_000 - 165_000 - 30_000 - 80_000 - 10_000 - 15_000, plan.left_to_plan_cents
    assert_equal [ 20_000, 30_000 ], [ line(fun, "Mar").carried_cents, line(car, "Mar").carried_cents ]
  end

  test "a lean month trims a bill's share like any other, but never a must-pay's" do
    income_sources(:paycheck).update!(plan_month: month("Jan"), frequency: "varies", amount: "1950")
    categories(:groceries).destroy!
    car = insurance(from: "Jan")
    plan = @budget.plan(month("Mar"))
    savings, bill = [ categories(:savings), car ].map { |category| plan.lines.find { _1.category == category } }
    assert_equal 19_500, savings.planned_cents
    assert bill.trimmed?
    assert_equal [ 10_500, 15_000, 30_000 ], [ bill.planned_cents, bill.wanted_cents, bill.carried_cents ]

    car.update!(essential: true)
    bill = @budget.plan(month("Mar")).lines.find { _1.category == car }
    assert_not bill.trimmed?
    assert_equal 15_000, bill.planned_cents
  end

  test "paying a bill from what's set aside isn't over the plan, so nobody hears it is" do
    this_month = Date.current.beginning_of_month
    car = @budget.categories.create!(name: "Car insurance", plan_type: "bill", amount: "900", every_months: 6,
                                     due_on: this_month, carries_from: this_month << 5)
    spend(car, this_month, 90_000)
    line = @budget.plan.lines.find { _1.category == car }
    assert_not line.over?
    assert_equal 0, line.left_cents
    BudgetAlerts.new(@budget).after_filing
    assert_not AlertSent.exists?(budget: @budget, key: "over:#{car.id}:#{this_month.strftime('%Y-%m')}")

    spend(car, this_month, 5_000) # $50 more than was set aside
    BudgetAlerts.new(@budget).after_filing
    assert AlertSent.exists?(budget: @budget, key: "over:#{car.id}:#{this_month.strftime('%Y-%m')}")
  end

  test "spending is read in one query however many months and categories carry" do
    car = insurance
    fun = fun_money
    spend(car, "Feb", 1_000)
    spend(fun, "Mar", 1_000)
    queries = 0
    counter = ->(*, payload) { queries += 1 if payload[:sql].include?("transaction_slices") && payload[:sql].include?("strftime") }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { @budget.plan(month("Dec")).lines }
    assert_equal 1, queries
  end
end
