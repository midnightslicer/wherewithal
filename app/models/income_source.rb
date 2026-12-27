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
#
# Each one is a box on the Month page to drop what comes in on. An amount of
# $0 (or blank) counts on nothing: what's dropped on it adds to its month.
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
  has_many :bank_transactions # let_go keeps them
  has_many :filing_rules, dependent: :delete_all

  validates :name, presence: true, length: { maximum: 60 }
  validates :frequency, inclusion: { in: FREQUENCIES.keys }
  validates :plans_on, inclusion: { in: PLANS_ON }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }, unless: -> { @amount_error }
  validate { errors.add(:amount, "isn't an amount we can read (try 2400 or $2,400.00)") if @amount_error }

  normalizes :name, with: ->(name) { name.squish }

  before_destroy :let_go
  before_create { self.position = (budget.income_sources.maximum(:position) || 0) + 1 if position.zero? }

  # Blank is $0: nothing to count on.
  def amount=(text)
    cents = text.to_s.strip.empty? ? 0 : Money.parse(text)
    @amount_error = cents ? nil : text.to_s
    self.amount_cents = cents if cents
  end

  def amount = Money.format_plain(amount_cents)

  def varies? = frequency == "varies"
  def follows_last_month? = varies? && plans_on == "last_month"

  # Nothing to plan on until something comes in.
  def counts_on_nothing? = amount_cents.to_i.zero? && !follows_last_month?

  # The usual monthly figure: a steady check spread over the year, or the
  # month a varying one can count on.
  def monthly_cents
    (amount_cents * FREQUENCIES.fetch(frequency).last / 12.0).round
  end

  # What `month` counts on from this source before anything arrives.
  # Following last month, it's what came in from it then; income filed under
  # no source in particular is this one's too, less what the others usually
  # bring. With no month to go on yet (no bank history), the amount stands
  # in. `received` (IncomeReceived) is for a plan that has read it already
  # for all its sources and months; it needs the month before too.
  def planned_cents_in(month, received: nil)
    return monthly_cents unless follows_last_month?

    before = month.to_date.beginning_of_month.prev_month
    received ||= IncomeReceived.new(budget, [ before ])
    return monthly_cents unless received.history?(before)

    others = budget.income_sources.reject { |source| source.id == id || received.from(source, before).positive? }.sum(&:monthly_cents)
    [ received.from(self, before) + [ received.unnamed(before) - others, 0 ].max, 0 ].max
  end

  # What it brings to `month`'s plan: what the month counts on, or what has
  # come in from it once that's more. Not for one that follows last month
  # (this month's extra is next month's plan), nor a check that's spread
  # over the year (the third one in a month is in the usual figure already).
  def brings_cents_in(month, received:)
    counted_on = planned_cents_in(month, received: received)
    return counted_on if follows_last_month? || (spread_over_the_year? && counted_on.positive?)

    [ counted_on, received.from(self, month) ].max
  end

  def frequency_label
    FREQUENCIES.fetch(frequency).first
  end

  private

  # Not the same number of checks every month.
  def spread_over_the_year? = (FREQUENCIES.fetch(frequency).last % 12).nonzero?

  # What came in from it still came in: it becomes other income.
  def let_go
    bank_transactions.update_all(income_source_id: nil, other_income: true)
  end
end
