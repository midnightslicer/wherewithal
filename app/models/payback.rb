# One person paying back part of a charge you paid for everyone: four movie
# tickets on your card, then Priya in cash, Sam by Zelle, and Jordan still
# to come. A row is a share of the charge, not the money itself: `owed_cents`
# is what the person owes, `paid_cents` what has come back so far, and
# `payment_transaction` (when linked) is the actual money-in transaction.
# The charge stays in the tray until everyone's paid back; while it's
# unsorted, linked payments stay in the tray too, and filing the charge
# under one category files them with it, so the month counts only your
# share. Expected-but-unpaid rows move no money; they just keep the list
# honest, across months if a payment comes in January.
class Payback < ApplicationRecord
  include RefreshesBudget

  METHODS = %w[cash zelle bank other].freeze
  METHOD_LABELS = { "cash" => "Cash", "zelle" => "Zelle", "bank" => "Bank account", "other" => "Other" }.freeze

  belongs_to :budget
  belongs_to :bank_transaction
  belongs_to :payment_transaction, class_name: "BankTransaction", optional: true

  normalizes :name, with: ->(name) { name.to_s.strip.presence }
  normalizes :note, with: ->(note) { note.to_s.strip.presence }

  validates :name, presence: true, length: { maximum: 80 }
  validates :owed_cents, numericality: { only_integer: true, greater_than: 0, less_than: 100_000_000_00 }
  validates :paid_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 100_000_000_00 }
  validates :method, inclusion: { in: METHODS }, allow_nil: true
  validates :note, length: { maximum: 500 }
  validates :payment_transaction_id, uniqueness: true, allow_nil: true
  validate :charge_is_money_out_on_this_budget
  validate :paid_within_owed
  validate :method_matches_paid
  validate :owed_within_charge
  validate :name_not_already_on_this_charge
  validate :payment_is_money_in_on_this_budget
  validate :paid_matches_linked_payment

  def remaining_cents = owed_cents.to_i - paid_cents.to_i
  def paid? = paid_cents.to_i.positive? && remaining_cents.zero?
  def partly_paid? = paid_cents.to_i.positive? && remaining_cents.positive?
  def unpaid? = paid_cents.to_i.zero?

  def method_label = METHOD_LABELS[method]

  # "Paid $20", "$12 still to come", or "Not paid yet".
  def status_text
    return "Paid #{Money.format(owed_cents)}" if paid?
    return "#{Money.format(remaining_cents)} still to come" if partly_paid?

    "Not paid yet"
  end

  # Whether a charge may take paybacks at all: money out, counting, and
  # either still waiting in the tray (the usual case: sort it once
  # everyone's paid back) or filed under a category. Filed as income or a
  # transfer, it's not a charge anyone is paying back.
  def self.chargeable?(transaction)
    transaction.amount_cents.negative? && !transaction.void? &&
      transaction.filed_as.in?([ nil, "category" ]) && transaction.bank_account&.included?
  end

  private

  def charge_is_money_out_on_this_budget
    return if bank_transaction.nil?

    if bank_transaction.budget_id != budget_id
      errors.add(:bank_transaction, "must be on this budget")
    elsif !bank_transaction.amount_cents.negative?
      errors.add(:bank_transaction, "must be money going out")
    elsif bank_transaction.void?
      errors.add(:bank_transaction, "doesn't count")
    end
  end

  def paid_within_owed
    return if owed_cents.nil? || paid_cents.nil?

    errors.add(:paid_cents, "can't be more than they owe") if paid_cents > owed_cents
  end

  def method_matches_paid
    errors.add(:method, "is needed when some of it is paid") if paid_cents.to_i.positive? && method.blank?
    errors.add(:method, "clear it while nothing is paid") if paid_cents.to_i.zero? && method.present?
  end

  def owed_within_charge
    return if bank_transaction.nil? || owed_cents.nil? || !bank_transaction.amount_cents.negative?

    others = bank_transaction.paybacks.where.not(id: id).sum(:owed_cents)
    if others + owed_cents.to_i > -bank_transaction.amount_cents
      errors.add(:owed_cents, "is more than the charge leaves for everyone")
    end
  end

  def name_not_already_on_this_charge
    return if bank_transaction.nil? || name.blank?

    # Case-insensitive, without a database collation to lean on.
    taken = bank_transaction.paybacks.where.not(id: id).pluck(:name).any? { |other| other.to_s.downcase == name.downcase }
    errors.add(:name, "is already on this charge") if taken
  end

  def payment_is_money_in_on_this_budget
    return if payment_transaction.nil?

    if payment_transaction.budget_id != budget_id
      errors.add(:payment_transaction, "must be on this budget")
    elsif payment_transaction.id == bank_transaction_id
      errors.add(:payment_transaction, "can't be the charge itself")
    elsif !payment_transaction.amount_cents.positive?
      errors.add(:payment_transaction, "must be money coming in")
    elsif payment_transaction.void?
      errors.add(:payment_transaction, "doesn't count")
    elsif !payment_transaction.bank_account&.included?
      errors.add(:payment_transaction, "is on an account that isn't in the budget")
    end
  end

  def paid_matches_linked_payment
    return if payment_transaction.nil? || paid_cents.nil?

    if paid_cents != payment_transaction.amount_cents.abs
      errors.add(:paid_cents, "must match the linked payment")
    end
  end
end
