# One month's income set by hand ("December plans on $6,200"), in place of
# the usual figure from the income sources. Other months are untouched.
# Handy for contract work (invoices you know are coming) and for the two
# months a year a check every two weeks comes three times.
class MonthIncome < ApplicationRecord
  include RefreshesBudget

  belongs_to :budget

  validates :month, presence: true, uniqueness: { scope: :budget_id }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }
  validate { errors.add(:amount, "isn't an amount we can read (try 4200 or $4,200.00)") if @amount_error }

  normalizes :month, with: ->(month) { month.to_date.beginning_of_month }

  def amount=(text)
    cents = Money.parse(text)
    @amount_error = cents ? nil : text.to_s
    self.amount_cents = cents if cents
  end

  def amount = Money.format_plain(amount_cents)
end
