# One month of a budget: what the plan says (income, and each category's
# share of it) next to what actually happened (transactions filed in that
# month). Loads everything in a few queries; the pages and the API
# both read it.
#
# The month's income is the usual figure from the income sources, unless
# someone set this month by hand (MonthIncome). When income varies, or the
# month was set by hand, the plan fits itself to it: it fills from the top
# (must-pays, then percentages, then everything else, in Plan order) and
# whatever doesn't fit is trimmed for this month only. A steady budget
# isn't trimmed: planning more than comes in shows as a shortfall to fix.
#
# Bills every few months, and categories that carry over what's left, bring
# a balance in from earlier months (CarriedBalances). It was planned in
# those months, so it isn't counted against this month's income.
class MonthPlan
  # `wanted_cents` is what the category asks for; `planned_cents` what it
  # gets this month (less only when a lean month trims it); `carried_cents`
  # what came in from earlier months (bills, carry-over; below nothing
  # after overspending); `due_on` the month a bill is saving for.
  Line = Data.define(:category, :planned_cents, :spent_cents, :wanted_cents, :carried_cents, :due_on) do
    def initialize(category:, planned_cents:, spent_cents:, wanted_cents:, carried_cents: 0, due_on: nil)
      super
    end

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

  attr_reader :budget, :month

  def initialize(budget, month)
    @budget = budget
    @month = month.to_date.beginning_of_month
  end

  # From the income sources, as every month is unless set by hand.
  def income_usual_cents
    @income_usual_cents ||= budget.income_sources.sum { |source| source.planned_cents_in(month) }
  end

  # Month => what it plans on for income, for many months at once (set by
  # hand, or the usual figure); CarriedBalances' percentages use it.
  def self.planned_incomes(budget, months)
    by_hand = budget.month_incomes.where(month: months).pluck(:month, :amount_cents).to_h
    months.to_h { |month| [ month, by_hand[month] || budget.income_sources.sum { |source| source.planned_cents_in(month) } ] }
  end

  # What this month plans on.
  def income_planned_cents
    @income_planned_cents ||= set_by_hand ? set_by_hand.amount_cents : income_usual_cents
  end

  # This month's income was set by hand (MonthIncome).
  def set_by_hand
    return @set_by_hand if defined?(@set_by_hand)

    @set_by_hand = budget.month_incomes.find_by(month: month)
  end

  def varies? = budget.income_varies?

  # The plan bends to the month (see the top): income varies or was set.
  def fits_to_income? = varies? || set_by_hand.present?

  # More came in than the month plans on.
  def extra_cents = [ income_received_cents - income_planned_cents, 0 ].max

  def income_received_cents
    @income_received_cents ||= filed.where(filed_as: "income").sum(:amount_cents)
  end

  # The categories in Plan page order: must pay first, then percentages,
  # then everything else.
  def lines
    @lines ||= begin
      spent = TransactionSlice.joins(:bank_transaction).merge(filed.spending)
                             .group(:category_id).sum(:amount_cents)
      categories = budget.categories.select(&:persisted?) # not one being built in a form
      carried = CarriedBalances.new(self, categories).to_h
      wanted = categories.to_h { |category| [ category.id, carried[category.id]&.wanted_cents || category.planned_cents(income_planned_cents) ] }
      fitted = fit(categories, wanted, spent)
      categories.map do |category|
        balance = carried[category.id]
        Line.new(category: category, planned_cents: fitted.fetch(category.id, wanted[category.id]), wanted_cents: wanted[category.id],
                 spent_cents: -spent.fetch(category.id, 0), carried_cents: balance&.carried_cents || 0, due_on: balance&.due_on)
      end
    end
  end

  def must_pay = lines.select { |line| line.category.essential? }
  def percentages = lines.select { |line| !line.category.essential? && line.category.percent? }
  def everything_else = lines.select { |line| !line.category.essential? && !line.category.percent? }

  def planned_cents = lines.sum(&:planned_cents)

  # What a lean month left out of the plan, and from how many categories.
  def trimmed_cents = lines.sum { |line| line.wanted_cents - line.planned_cents }
  def trimmed_lines = lines.select(&:trimmed?)

  # What's not given a job yet: income minus every category's plan.
  def left_to_plan_cents = income_planned_cents - planned_cents

  # After the must-pays, what there is to plan the rest around.
  def after_must_pay_cents = income_planned_cents - must_pay.sum(&:planned_cents)

  def spent_cents = lines.sum(&:spent_cents)

  # Money spent from categories that have since been removed, so the month
  # still adds up.
  def spent_elsewhere_cents
    @spent_elsewhere_cents ||= -TransactionSlice.joins(:bank_transaction).merge(filed.spending)
                                                .where(category_id: budget.all_categories.where.not(archived_at: nil).select(:id))
                                                .sum(:amount_cents)
  end

  def unsorted_count
    @unsorted_count ||= budget.bank_transactions.counted.unsorted.in_month(month).count
  end

  def current? = month == Date.current.beginning_of_month
  def previous = month.prev_month
  def following = month.next_month

  def label = month.strftime("%B %Y")

  private

  # Category id => cents it gets, filling from the top while income lasts.
  # Must-pays are never trimmed: if they don't fit, it shows as a shortfall.
  # Nor is anything trimmed below what's already spent from it: that money
  # is gone, so it comes out of what's left for the categories after it.
  # (A bill's or carry-over's share is trimmed like any other; what carried
  # in from earlier months is still there.)
  def fit(categories, wanted_by_id, spent)
    return {} unless fits_to_income?

    must, rest = categories.partition(&:essential?)
    ordered = rest.select(&:percent?) + rest.reject(&:percent?)
    available = income_planned_cents - must.sum { |category| wanted_by_id.fetch(category.id) }
    ordered.to_h do |category|
      wanted = wanted_by_id.fetch(category.id)
      share = [ [ available, 0 ].max, [ -spent.fetch(category.id, 0), 0 ].max ].max.clamp(0, wanted)
      available -= share
      [ category.id, share ]
    end
  end

  def filed
    budget.bank_transactions.counted.in_month(month)
  end
end
