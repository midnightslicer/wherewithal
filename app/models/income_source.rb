# Money coming in. Steady income is one check and how often it comes; the
# plan works in months, so it becomes a monthly figure (a check every two
# weeks is 26 a year, so 26/12 of a check a month).
#
# Income that varies (contracting, freelancing, commission) has no check
# to go on, so it plans on one of two things (`plans_on`):
#   "amount"     a month you can count on (the lean month); anything more
#                that comes in is extra, to give a job when it lands.
#   "last_month" whatever came in the month before, so the plan follows
#                the work by itself. `amount_cents` stands in until there's
#                a month to go on.
class IncomeSource < ApplicationRecord
  include RefreshesBudget

  FREQUENCIES = {
    "weekly" => [ "Every week", 52 ],
    "biweekly" => [ "Every two weeks", 26 ],
    "semimonthly" => [ "Twice a month", 24 ],
    "monthly" => [ "Once a month", 12 ],
    "quarterly" => [ "Every three months", 4 ],
    "yearly" => [ "Once a year", 1 ],
    "varies" => [ "It varies", 12 ]
  }.freeze
  PLANS_ON = %w[amount last_month].freeze

  belongs_to :budget

  validates :name, presence: true, length: { maximum: 60 }
  validates :frequency, inclusion: { in: FREQUENCIES.keys }
  validates :plans_on, inclusion: { in: PLANS_ON }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0, less_than: 100_000_000_00 }
  validate { errors.add(:amount, "isn't an amount we can read (try 2400 or $2,400.00)") if @amount_error }

  normalizes :name, with: ->(name) { name.squish }

  before_create { self.position = (budget.income_sources.maximum(:position) || 0) + 1 if position.zero? }

  def amount=(text)
    cents = Money.parse(text)
    @amount_error = cents ? nil : text.to_s
    self.amount_cents = cents if cents
  end

  def amount = Money.format_plain(amount_cents)

  def varies? = frequency == "varies"
  def follows_last_month? = varies? && plans_on == "last_month"

  # The usual monthly figure: a steady check spread over the year, or the
  # month a varying one can count on.
  def monthly_cents
    (amount_cents * FREQUENCIES.fetch(frequency).last / 12.0).round
  end

  # What this source brings to `month`'s plan. Following last month, it's
  # what came in then, less the budget's other income (all income is
  # filed alike, so the rest is this source's); with no month to go on yet
  # (no bank history), the amount stands in. `received` is what came in by
  # month (Budget#income_received_by_month), for a plan that has read it
  # already for all its sources and months.
  def planned_cents_in(month, received: nil)
    return monthly_cents unless follows_last_month?

    before = month.to_date.beginning_of_month.prev_month
    earned = received ? received[before] : budget.income_received_in(before)
    return monthly_cents if earned.nil?

    others = budget.income_sources.reject { |source| source.id == id }.sum(&:monthly_cents)
    [ earned - others, 0 ].max
  end

  def frequency_label
    FREQUENCIES.fetch(frequency).first
  end
end
