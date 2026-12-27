# One month of a budget: what the plan says (income, and each category's
# share of it) next to what actually happened (transactions filed in that
# month). Loads everything in a few queries; the pages and the API
# both read it.
#
# The month's income is what the income sources usually bring, or what has
# come in from one once that's more (IncomeSource#brings_cents_in), plus any
# other income (a gift): dropping $3,000 on a source that counts on nothing
# makes the month $3,000 bigger, the percentages with it. Unless someone set
# this month by hand (MonthIncome), which stands as it is. When income varies, or the
# month was set by hand, the plan fits itself to it: it fills from the top
# (must-pays, then percentages, then everything else, in Plan order) and
# whatever doesn't fit is trimmed for this month only. A steady budget
# isn't trimmed: planning more than comes in shows as a shortfall to fix.
#
# Bills every few months, and categories that carry over what's left, bring
# a balance in from earlier months (CarriedBalances). It was planned in
# those months, so it isn't counted against this month's income.
#
# Everything is as this month has it (PlanTimeline). Money spent from a
# category, or received from an income, that isn't in this month's plan is
# still a line, planned at nothing: the month always adds up.
class MonthPlan
  # `wanted_cents` is what the category asks for; `planned_cents` what it
  # gets this month (less only when a lean month trims it); `carried_cents`
  # what came in from earlier months (bills, carry-over; below nothing
  # after overspending); `due_on` the month a bill is saving for.
  Line = Data.define(:category, :planned_cents, :spent_cents, :wanted_cents, :carried_cents, :due_on) do
    def initialize(category:, planned_cents:, spent_cents:, wanted_cents:, carried_cents: 0, due_on: nil)
      super
    end

    # In this month's plan, not just spent from.
    def in_plan? = category.on_plan?
    def trimmed? = planned_cents < wanted_cents
    # What there is to spend this month: its share and what carried in.
    def available_cents = carried_cents + planned_cents
    def left_cents = available_cents - spent_cents
    def over? = spent_cents > available_cents
    def carried? = !carried_cents.zero?
    # 0..100 for a progress bar (over the plan stays at 100).
    def progress = available_cents.positive? ? [ (spent_cents * 100.0 / available_cents).round, 100 ].min : (spent_cents.positive? ? 100 : 0)

    # A bill: 0..100 of it set aside so far.
    def saved_progress
      bill = category.amount_cents
      bill.positive? ? (left_cents * 100.0 / bill).round.clamp(0, 100) : 0
    end
  end

  attr_reader :budget, :month, :timeline

  def initialize(budget, month)
    @budget = budget
    @timeline = budget.timeline
    @month = month.to_date.beginning_of_month
  end

  # The month's income sources, and any other that something came in from.
  def income_sources
    @income_sources ||= self.class.sources_in(timeline, month, received)
  end

  def self.sources_in(timeline, month, received)
    planned = timeline.income_sources(month)
    planned + (received.source_ids(month) - planned.map(&:id)).filter_map { |id| timeline.income_source(id, month) }
  end

  # What the income sources usually bring, before anything arrives.
  def income_usual_cents
    @income_usual_cents ||= income_sources.sum { |source| income_counted_on(source) }
  end

  # What the month plans on unless it's set by hand.
  def income_unset_cents
    @income_unset_cents ||= self.class.income_in(timeline, month, received)
  end

  # One month's income from the sources and everything else that came in.
  def self.income_in(timeline, month, received)
    sources = sources_in(timeline, month, received)
    sources.sum { |source| source.brings_cents_in(month, received: received, sources: sources) } + received.other(month)
  end

  # What one source brings to this month.
  def income_from(source)
    source.brings_cents_in(month, received: received, sources: income_sources)
  end

  # What the month counts on from it, and what has come in from it so far.
  def income_counted_on(source) = source.planned_cents_in(month, received: received, sources: income_sources)
  def income_received_from(source) = received.from(source, month)
  def other_income_cents = received.other(month)
  # Filed as income under no source: part of the usual pay (AddIncomeBoxes).
  def unnamed_income_cents = received.unnamed(month)

  # Month => what it plans on for income, for many months at once (set by
  # hand, or from what comes in); CarriedBalances' percentages use it.
  def self.planned_incomes(timeline, months)
    budget = timeline.budget
    by_hand = budget.month_incomes.where(month: months).pluck(:month, :amount_cents).to_h
    received = IncomeReceived.new(budget, months.flat_map { |month| [ month.prev_month, month ] })
    months.to_h { |month| [ month, by_hand[month] || income_in(timeline, month, received) ] }
  end

  # What this month plans on.
  def income_planned_cents
    @income_planned_cents ||= set_by_hand ? set_by_hand.amount_cents : income_unset_cents
  end

  # This month's income was set by hand (MonthIncome).
  def set_by_hand
    return @set_by_hand if defined?(@set_by_hand)

    @set_by_hand = budget.month_incomes.find_by(month: month)
  end

  # Some income varies (contract work), so there's no usual month to plan
  # on. One that counts on nothing can't fall short.
  def varies? = income_sources.any? { |source| source.on_plan? && source.varies? && !source.counts_on_nothing? }

  # The plan bends to the month (see the top): income varies or was set.
  def fits_to_income? = varies? || set_by_hand.present?

  # More came in than the month plans on.
  def extra_cents = [ income_received_cents - income_planned_cents, 0 ].max

  def income_received_cents = received.total(month)

  # The categories in Plan page order: must pay first, then percentages,
  # then everything else.
  def lines
    @lines ||= begin
      spent = slices_by_category
      planned = timeline.categories(month)
      categories = planned + (spent.keys - planned.map(&:id)).filter_map { |id| timeline.category(id, month) }
      carried = CarriedBalances.new(self, categories).to_h
      wanted = categories.to_h { |category| [ category.id, category.on_plan? ? carried[category.id]&.wanted_cents || category.planned_cents(income_planned_cents) : 0 ] }
      fitted = fit(categories, wanted, spent, income_planned_cents)
      categories.map do |category|
        balance = carried[category.id]
        Line.new(category: category, planned_cents: fitted.fetch(category.id, wanted[category.id]), wanted_cents: wanted[category.id],
                 spent_cents: -spent.fetch(category.id, 0), carried_cents: balance&.carried_cents || 0, due_on: balance&.due_on)
      end
    end
  end

  def must_pay = planned_lines.select { |line| line.category.essential? }
  def percentages = planned_lines.select { |line| !line.category.essential? && line.category.percent? }
  def everything_else = planned_lines.select { |line| !line.category.essential? && !line.category.percent? }
  # Spent from this month without being in its plan.
  def unplanned = lines.reject(&:in_plan?)

  def planned_cents = lines.sum(&:planned_cents)

  # What a lean month left out of the plan, and from how many categories.
  def trimmed_cents = lines.sum { |line| line.wanted_cents - line.planned_cents }
  def trimmed_lines = lines.select(&:trimmed?)

  # What's not given a job yet: income minus every category's plan.
  def left_to_plan_cents = income_planned_cents - planned_cents

  # The month's income in two parts. Planned: what the sources can be
  # counted on for, so what a category can ask for month after month (all
  # of a month set by hand to less). Unplanned: whatever this month has on
  # top (a gift, a source that counts on nothing), which may not come again.
  def planned_income_cents = [ income_usual_cents, income_planned_cents ].min
  def unplanned_income_cents = income_planned_cents - planned_income_cents

  # What's left to plan of each; together they're left_to_plan_cents. The
  # percentages take their share of both.
  def left_of_planned_income_cents = planned_income_cents - shares_of_planned_income.values.sum
  def left_of_unplanned_income_cents = left_to_plan_cents - left_of_planned_income_cents

  # What a line would get if only the planned income came in.
  def share_of_planned_income(line) = shares_of_planned_income.fetch(line.category.id)

  # After the must-pays, what there is to plan the rest around.
  def after_must_pay_cents = income_planned_cents - must_pay.sum(&:planned_cents)

  def spent_cents = lines.sum(&:spent_cents)

  def unsorted_count
    @unsorted_count ||= budget.bank_transactions.counted.unsorted.in_month(month).count
  end

  # What this month has of its own, apart from the plan (its income set by
  # hand is one too: `set_by_hand`).
  def own_changes = @own_changes ||= timeline.own_changes(month)
  def own? = own_changes.any? || set_by_hand.present?

  def current? = month == Date.current.beginning_of_month
  def future? = month > Date.current
  def previous = month.prev_month
  def following = month.next_month

  def label = month.strftime("%B %Y")

  private

  def planned_lines = lines.select(&:in_plan?)

  # This month's income by where it came from (and last month's, for a
  # source that follows it).
  def received = @received ||= IncomeReceived.new(budget, [ month.prev_month, month ])

  # Category id => cents it would get from the planned income alone.
  def shares_of_planned_income
    @shares_of_planned_income ||= if unplanned_income_cents.zero?
      lines.to_h { |line| [ line.category.id, line.planned_cents ] }
    else
      wanted = lines.to_h do |line|
        percent = line.in_plan? && line.category.percent?
        [ line.category.id, percent ? line.category.planned_cents(planned_income_cents) : line.wanted_cents ]
      end
      wanted.merge(fit(lines.map(&:category), wanted, slices_by_category, planned_income_cents))
    end
  end

  # Category id => cents it gets, filling from the top while income lasts.
  # Must-pays are never trimmed: if they don't fit, it shows as a shortfall.
  # Nor is anything trimmed below what's already spent from it: that money
  # is gone, so it comes out of what's left for the categories after it.
  # (A bill's or carry-over's share is trimmed like any other; what carried
  # in from earlier months is still there.)
  def fit(categories, wanted_by_id, spent, income_cents)
    return {} unless fits_to_income?

    must, rest = categories.partition(&:essential?)
    ordered = rest.select(&:percent?) + rest.reject(&:percent?)
    available = income_cents - must.sum { |category| wanted_by_id.fetch(category.id) }
    ordered.to_h do |category|
      wanted = wanted_by_id.fetch(category.id)
      share = [ [ available, 0 ].max, [ -spent.fetch(category.id, 0), 0 ].max ].max.clamp(0, wanted)
      available -= share
      [ category.id, share ]
    end
  end

  # Category id => this month's slices added up (money out is negative),
  # removed categories included.
  def slices_by_category
    @slices_by_category ||= TransactionSlice.joins(:bank_transaction).merge(filed.spending).group(:category_id).sum(:amount_cents)
  end

  def filed
    budget.bank_transactions.counted.in_month(month)
  end
end
