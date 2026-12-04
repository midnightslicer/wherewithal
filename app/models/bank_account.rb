# A Mercury account (checking, savings, or an IO credit card) on a budget.
# Brought in and kept up to date by MercuryImport; the only thing anyone
# changes here is whether it counts (`included`) and its nickname.
#
# Or the budget's Cash (`account_type` "cash", no Mercury connection): its
# transactions are typed in by people (CashEntry). One per budget, made
# the first time someone adds cash.
class BankAccount < ApplicationRecord
  belongs_to :budget
  belongs_to :mercury_connection, optional: true
  has_many :bank_transactions, dependent: :delete_all

  scope :counted, -> { where(included: true) }
  scope :in_display_order, -> { order(:account_type, :name, :id) }

  validates :name, presence: true
  validates :account_type, inclusion: { in: %w[deposit credit cash] }
  validates :mercury_connection, presence: true, unless: :cash?

  def credit?
    account_type == "credit"
  end

  def cash? = account_type == "cash"

  def self.cash_for(budget)
    budget.bank_accounts.find_by(account_type: "cash") ||
      budget.bank_accounts.create!(account_type: "cash", mercury_id: "cash", name: "Cash", kind: "cash")
  end

  # "Checking ••4821", "Mercury credit".
  # "Checking ••4821". Mercury's own names often carry the last four
  # already ("Mercury Checking ••9542"), so they aren't added twice.
  def label
    base = nickname.presence || name
    last_four.present? && !base.to_s.include?(last_four) ? "#{base} ••#{last_four}" : base
  end
end
