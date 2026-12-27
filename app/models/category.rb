# Somewhere money goes every month. Planned either as the same dollars each
# month (internet, subscriptions, groceries), as a percent of the month's
# income (savings, tithe, fun money), or as a bill every few months (car
# insurance, a yearly subscription) saved for a little each month. "Must
# pay" ones (`essential`) are the non-negotiable bills: the Plan page fills
# those in first and plans everything else around what's left.
#
# All of that is kept by month (Planned): the row is only the name and where
# it sits in the list, which are the same in every month.
#
# Bills always carry their balance from month to month; the others do when
# `carry_over` is ticked. A percent's share can be rounded up to the next
# $5 (`round_up`). `carries_from` is the month the balance starts
# (when the bill was added, or carrying was turned on); CarriedBalances does
# the arithmetic.
class Category < ApplicationRecord
  include Planned

  PLAN_TYPES = %w[amount percent bill].freeze
  # How often a bill comes: months => what the form says.
  BILL_EVERY = { 2 => "Every 2 months", 3 => "Every 3 months", 4 => "Every 4 months",
                 6 => "Every 6 months", 12 => "Once a year" }.freeze
  ROUND_UP_TO_CENTS = 5_00

  plans :essential, :boolean, default: false
  plans :plan_type, :string, default: "amount"
  plans :amount_cents, :integer, default: 0
  plans :percent_bps, :integer, default: 0
  plans :round_up, :boolean, default: false
  plans :every_months, :integer
  plans :due_on, :date
  plans :set_aside_cents, :integer, default: 0
  plans :carry_over, :boolean, default: false
  plans :carries_from, :date

  belongs_to :budget
  has_many :transaction_slices, dependent: :restrict_with_exception
  has_many :filing_rules, dependent: :delete_all

  validates :name, presence: true, length: { maximum: 60 }
  validates :plan_type, inclusion: { in: PLAN_TYPES }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }
  validates :percent_bps, numericality: { only_integer: true, in: 0..10_000 }
  validates :set_aside_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }
  validate :name_unused, if: -> { name.present? }
  validate :bill_complete, if: :bill?

  scope :named, ->(name) { where("LOWER(name) = ?", name.squish.downcase) }

  normalizes :name, with: ->(name) { name.squish }

  before_create { self.position = (budget.categories.maximum(:position) || 0) + 1 if position.zero? }
  before_save :settle_carrying

  attr_reader :amount_error

  def percent? = plan_type == "percent"
  def bill? = plan_type == "bill"

  # Its balance carries from month to month.
  def carries? = bill? || carry_over?

  # "$1,249.50" or "1249.5" in, cents out; unreadable is an error, never $0.
  def amount=(text)
    cents = Money.parse(text)
    if cents
      @amount_error = nil
      self.amount_cents = cents
    else
      @amount_error = text.to_s
    end
  end

  def amount = Money.format_plain(amount_cents)

  # "10", "12.5", "7%" in; basis points out.
  def percent=(text)
    value = text.to_s.delete("%").strip
    if value.match?(/\A\d+(\.\d{1,2})?\z/)
      @percent_error = nil
      self.percent_bps = (BigDecimal(value) * 100).round
    else
      @percent_error = text.to_s
    end
  end

  def percent = percent_bps / 100.0

  # "Already set aside" for a new bill: "$300" in, cents out; blank is none.
  def set_aside=(text)
    @set_aside_error = nil
    return self.set_aside_cents = 0 if text.to_s.strip.empty?

    cents = Money.parse(text)
    if cents
      self.set_aside_cents = cents
    else
      @set_aside_error = text.to_s
    end
  end

  def set_aside = set_aside_cents.to_i.positive? ? Money.format_plain(set_aside_cents) : nil

  # "2027-03" from the form: a month the bill is due (any one of its due
  # months anchors them all).
  def due_month=(text)
    self.due_on = text.to_s.match?(/\A\d{4}-\d{2}\z/) ? Date.strptime(text.to_s, "%Y-%m") : nil
  rescue Date::Error
    self.due_on = nil
  end

  def due_month = due_on&.strftime("%Y-%m")

  # What this category asks for in a month with `income_cents` coming in,
  # leaving any carried balance aside. A bill's share really depends on
  # what's set aside (CarriedBalances works it out); this is its even share.
  def planned_cents(income_cents)
    if percent?
      share = (income_cents * percent_bps / 10_000.0).round
      round_up? ? share.ceildiv(ROUND_UP_TO_CENTS) * ROUND_UP_TO_CENTS : share
    elsif bill? then Category.whole_dollars_up(amount_cents.to_f / every_months)
    else amount_cents
    end
  end

  # ----- Bills: due months recur every `every_months` from `due_on`. -----

  def self.months_between(from, to) = (to.year * 12 + to.month) - (from.year * 12 + from.month)

  # Cents rounded up to whole dollars (nothing for nothing).
  def self.whole_dollars_up(cents) = cents.positive? ? (cents / 100.0).ceil * 100 : 0

  def due_in?(month) = (Category.months_between(due_on, month) % every_months).zero?

  # The first due month on or after `month`.
  def next_due(month)
    month = month.to_date.beginning_of_month
    offset = Category.months_between(due_on, month) % every_months
    offset.zero? ? month : month >> (every_months - offset)
  end

  # The due month a payment in `month` is for: the nearest one, or the
  # earlier of two equally near (paying late is commoner than early).
  def nearest_due(month)
    month = month.to_date.beginning_of_month
    offset = Category.months_between(due_on, month) % every_months
    offset * 2 <= every_months ? month << offset : month >> (every_months - offset)
  end

  def every_label = BILL_EVERY.fetch(every_months, "Every #{every_months} months")

  # Something is filed under it.
  def used? = transaction_slices.exists?

  validate do
    # Only the one that matches the plan type counts: the form sends both.
    errors.add(:amount, "isn't an amount we can read (try 120 or $1,249.50)") if @amount_error && plan_type == "amount"
    errors.add(:percent, "isn't a percent we can read (try 10 or 12.5)") if @percent_error && percent?
    errors.add(:base, "Already set aside isn't an amount we can read (try 300 or $1,249.50)") if @set_aside_error && bill?
  end

  private

  def name_unused
    errors.add(:name, "is already a category") if budget.categories.named(name).where.not(id: id).exists?
  end

  def bill_complete
    if @amount_error.present?
      errors.add(:base, "The bill isn't an amount we can read (try 900 or $1,249.50)")
    elsif @amount_error || !amount_cents.to_i.positive?
      errors.add(:base, "How much is the bill? Put in more than $0")
    end
    errors.add(:base, "How often does the bill come? Choose one") unless BILL_EVERY.key?(every_months)
    errors.add(:base, "When is the bill next due? Choose a month") if due_on.nil?
  end

  # Bills always carry, from when they're added (or became a bill); others
  # from the month carrying is turned on, until it's turned off. Tests (and
  # anything else that knows better) may set `carries_from` themselves.
  def settle_carrying
    self.round_up = false unless percent?
    if bill?
      self.due_on = due_on.beginning_of_month
      starting = new_record? || starting_over? || plan_type_changed?
      self.carries_from = plan_month if starting && !carries_from_changed?
      self.carry_over = false
    else
      self.every_months = nil
      self.due_on = nil
      self.set_aside_cents = 0
      if carry_over?
        starting = new_record? || starting_over? || carry_over_changed? || plan_type_was == "bill"
        self.carries_from = plan_month if starting && !carries_from_changed?
      else
        self.carries_from = nil
      end
    end
    self.carries_from = carries_from&.beginning_of_month
  end
end
