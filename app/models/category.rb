# Somewhere money goes every month. Planned either as the same dollars each
# month (internet, subscriptions, groceries) or as a percent of the month's
# income (savings, tithe, fun money). "Must pay" ones (`essential`) are the
# non-negotiable bills: the Plan page fills those in first and plans
# everything else around what's left.
class Category < ApplicationRecord
  include RefreshesBudget

  PLAN_TYPES = %w[amount percent].freeze

  belongs_to :budget
  has_many :bank_transactions, dependent: :nullify
  has_many :filing_rules, dependent: :delete_all

  validates :name, presence: true, length: { maximum: 60 }
  validates :plan_type, inclusion: { in: PLAN_TYPES }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }
  validates :percent_bps, numericality: { only_integer: true, in: 0..10_000 }
  validate :name_unused, if: -> { name.present? && archived_at.nil? }

  normalizes :name, with: ->(name) { name.squish }

  before_create { self.position = (budget.all_categories.maximum(:position) || 0) + 1 if position.zero? }

  attr_reader :amount_error

  def percent? = plan_type == "percent"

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

  # What this category gets in a month with `income_cents` coming in.
  def planned_cents(income_cents)
    percent? ? (income_cents * percent_bps / 10_000.0).round : amount_cents
  end

  # Removing one that transactions were filed under keeps it (archived), so
  # past months still say where the money went.
  def retire!
    if bank_transactions.exists?
      transaction do
        filing_rules.delete_all
        update!(archived_at: Time.current)
      end
    else
      destroy!
    end
  end

  validate do
    # Only the one that matches the plan type counts: the form sends both.
    errors.add(:amount, "isn't an amount we can read (try 120 or $1,249.50)") if @amount_error && !percent?
    errors.add(:percent, "isn't a percent we can read (try 10 or 12.5)") if @percent_error && percent?
  end

  private

  def name_unused
    taken = budget.categories.where("LOWER(name) = ?", name.downcase).where.not(id: id).exists?
    errors.add(:name, "is already a category") if taken
  end
end
