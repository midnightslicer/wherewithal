# A Mercury account (checking, savings, or an IO credit card) on a budget.
# Brought in and kept up to date by MercuryImport; the only thing anyone
# changes here is whether it counts (`included`) and its nickname.
class BankAccount < ApplicationRecord
  belongs_to :budget
  belongs_to :mercury_connection
  has_many :bank_transactions, dependent: :delete_all

  scope :counted, -> { where(included: true) }
  scope :in_display_order, -> { order(:account_type, :name, :id) }

  validates :name, presence: true
  validates :account_type, inclusion: { in: %w[deposit credit] }

  def credit?
    account_type == "credit"
  end

  # "Checking ••4821", "Mercury credit".
  def label
    base = nickname.presence || name
    last_four.present? ? "#{base} ••#{last_four}" : base
  end
end
