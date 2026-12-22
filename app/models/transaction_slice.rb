# One part of a charge. Slices keep their parent's sign (negative for
# spending, positive for a return) and, while filed, add up to it exactly.
# Only a $0 transaction has a $0 slice.
# Receipt items are detail only: tax and quantity lines need not match the
# slice amount.
class TransactionSlice < ApplicationRecord
  MAX_PER_TRANSACTION = 30
  MAX_ITEMS = 100

  belongs_to :bank_transaction, inverse_of: :slices
  belongs_to :category, inverse_of: :transaction_slices

  attribute :items, :json, default: -> { [] }

  validates :bank_transaction, presence: true
  validates :category, presence: true
  validates :amount_cents, numericality: { only_integer: true, less_than: 100_000_000_00 }
  validates :note, length: { maximum: 500 }
  validate :category_and_sign_match_parent
  validate :items_are_receipt_details

  normalizes :note, with: ->(note) { note.to_s.strip.presence }

  def amount = Money.format_plain(amount_cents)

  private

  def category_and_sign_match_parent
    return if bank_transaction.nil? || category.nil?

    if category.budget_id != bank_transaction.budget_id
      errors.add(:category, "must be on this budget")
    end
    unless amount_fits?(amount_cents.to_i, bank_transaction.amount_cents.to_i)
      errors.add(:amount_cents, "must have the same sign as the transaction")
    end
  end

  def amount_fits?(cents, total)
    return !cents.zero? unless bank_transaction.filed_as == "category"

    total.zero? ? cents.zero? : (cents * total).positive?
  end

  def items_are_receipt_details
    items = self.items
    unless items.is_a?(Array)
      errors.add(:items, "must be a list of receipt items")
      return
    end
    if items.size > MAX_ITEMS
      errors.add(:items, "can have at most #{MAX_ITEMS} items")
      return
    end
    items.each do |item|
      unless item.is_a?(Hash)
        errors.add(:items, "must be receipt items with a name")
        next
      end
      if item["name"].to_s.strip.blank? || item["name"].to_s.length > 200
        errors.add(:items, "needs a name of 200 characters or less for each item")
      end
      if item.key?("amount_cents") && !item["amount_cents"].nil? &&
         (!item["amount_cents"].is_a?(Integer) || item["amount_cents"].abs >= 100_000_000_00)
        errors.add(:items, "has an amount we can't read")
      end
    end
  end
end
