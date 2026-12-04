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
  # "Checking ••4821". Mercury's own names often carry the last four
  # already ("Mercury Checking ••9542"), so they aren't added twice.
  def label
    base = nickname.presence || name
    last_four.present? && !base.to_s.include?(last_four) ? "#{base} ••#{last_four}" : base
  end
end
