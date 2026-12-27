# What carries into one month from earlier ones, for the categories whose
# balance carries (Category#carries?), and what a bill asks for this month.
# MonthPlan reads it; spending is loaded in one grouped query for all of
# them, so a month costs the same however far back the balances go.
#
# Carrying over what's left (set amount or percent, `carry_over`): what
# comes into a month is the sum, over the months since carrying started,
# of that month's plan less what was spent. Overspending carries too.
#
# A bill every few months is saved for a little each month so the money is
# there by the due month: its share is what's still needed spread over the
# months left (this one included), in whole dollars. Paying it draws the
# balance down. Each month's spending counts toward the nearest due month
# (the earlier of two equally near), so a bill paid a month early or late
# is still that bill:
#
# - paid early: once at least half the upcoming bill is paid, the month
#   saves toward the one after;
# - paid late: until the nearest due month's bill is paid (or the month is
#   nearer the next one), what it needs stays set aside for it, and the
#   share goes toward the next one as usual;
# - never paid: the money counts toward the next one;
# - paid twice, or paid before it was all saved: the balance goes below
#   nothing and the next months make it up, over the next cycle.
#
# Each earlier month counts as it was planned then (PlanTimeline), so making
# a bill dearer in December doesn't change what November put away. A lean
# month's trim isn't remembered: later months assume each earlier month got
# its share.
#
# Looking ahead, a month that isn't over is expected to go to plan: its
# spending money spent and its bill paid, so April isn't promised money
# that January will use.
class CarriedBalances
  # `due_on` is the month a bill is saving toward (or the past month whose
  # bill is still waiting to be paid); nil for everything else.
  Balance = Data.define(:carried_cents, :wanted_cents, :due_on)

  def initialize(plan, categories)
    @plan = plan
    @month = plan.month
    @categories = categories.select { |category| category.on_plan? && category.carries? && category.carries_from }
  end

  # Category id => Balance, for the carrying ones.
  def to_h
    @to_h ||= @categories.to_h { |category| [ category.id, balance(category) ] }
  end

  private

  def balance(category)
    start = category.carries_from
    if start > @month
      # Before it started carrying: nothing carried, an ordinary month.
      wanted = category.planned_cents(@plan.income_planned_cents)
      Balance.new(carried_cents: 0, wanted_cents: wanted, due_on: (category.next_due(@month) if category.bill?))
    elsif category.bill?
      bill(category, start)
    else
      carried = months(start).sum do |month|
        left = planned(category, month) - spent(category, month)
        over?(month) ? left : [ left, 0 ].min
      end
      Balance.new(carried_cents: carried, wanted_cents: category.planned_cents(@plan.income_planned_cents), due_on: nil)
    end
  end

  # Runs the bill forward from its first month to this one.
  def bill(category, start)
    saved = category.set_aside_cents
    paid = Hash.new(0) # due month => spent toward it in the months so far
    month = start
    loop do
      was = as_planned(category, month)
      share, due = was.bill? ? bill_share(was, month, saved, paid, start) : [ planned(category, month), nil ]
      return Balance.new(carried_cents: saved, wanted_cents: share, due_on: due) if month == @month

      share = 0 if was.plan_change&.off?
      spent = spent(category, month)
      if was.bill?
        toward = was.nearest_due(month)
        spent = [ spent, was.amount_cents - paid[toward] ].max if was.due_in?(month) && !over?(month)
        paid[toward] += spent
      end
      saved += share - spent
      month = month.next_month
    end
  end

  # [this month's share, the due month it's for] given what's set aside
  # before the month and what's been paid toward each due month before it.
  def bill_share(category, month, saved, paid, start)
    bill = category.amount_cents
    paid_enough = ->(due) { paid[due] * 2 >= bill }

    # A bill that came due (since saving started) and hasn't been paid yet
    # keeps its money.
    nearest = category.nearest_due(month)
    waiting = nearest < month && nearest >= start && !paid_enough.(nearest) ? [ bill - paid[nearest], 0 ].max : 0

    target = category.next_due(month)
    target = target >> category.every_months if paid_enough.(target)
    months_left = Category.months_between(month, target) + 1

    toward_next = saved - waiting
    now = 0
    if waiting.positive? && toward_next.negative?
      now = -toward_next # what the waiting bill still lacks: all of it now
      toward_next = 0
    end
    needed = bill - toward_next # a balance below nothing is made up over the months left
    share = now + Category.whole_dollars_up(needed.to_f / months_left).clamp(0, [ needed, 0 ].max)
    [ share, waiting.positive? ? nearest : target ]
  end

  # The category as an earlier month had it; before it was in the plan at
  # all, as it started.
  def as_planned(category, month) = month == @month ? category : @plan.timeline.version(category, month)

  def planned(category, month)
    was = as_planned(category, month)
    return 0 if was.plan_change&.off?

    was.percent? ? was.planned_cents(incomes.fetch(month) { @plan.income_planned_cents }) : was.planned_cents(0)
  end

  def over?(month) = month < Date.current.beginning_of_month

  # Earlier months since `start`, oldest first.
  def months(start)
    list = []
    month = start
    while month < @month
      list << month
      month = month.next_month
    end
    list
  end

  def spent(category, month) = spending.fetch([ category.id, month ], 0)

  # [category id, month] => cents spent (refunds count against it), for
  # the months before this one since the earliest carrying category began.
  def spending
    @spending ||= begin
      from = @categories.map(&:carries_from).min
      if from.nil? || from >= @month
        {}
      else
        transactions = @plan.budget.bank_transactions.counted.spending
        TransactionSlice.joins(:bank_transaction).merge(transactions)
                        .where(transaction_slices: { category_id: @categories.map(&:id) },
                               bank_transactions: { occurred_on: from...@month })
                        .group("transaction_slices.category_id", Arel.sql("strftime('%Y-%m-01', bank_transactions.occurred_on)"))
                        .sum(:amount_cents)
                        .to_h { |(id, month), cents| [ [ id, Date.parse(month) ], -cents ] }
      end
    end
  end

  # What each earlier month planned on for income, for percentages (read
  # only if there's one).
  def incomes
    @incomes ||= begin
      from = @categories.map(&:carries_from).min
      from && from < @month ? MonthPlan.planned_incomes(@plan.timeline, months(from)) : {}
    end
  end
end
