# A bank account (checking, savings, or a credit card) on a budget: from
# Mercury, or from another bank through Plaid. Brought in and kept up to date
# by MercuryImport or PlaidImport; the only thing anyone changes here is
# whether it counts (`included`) and its nickname. `mercury_id` is the bank's
# id for it, whichever of the two it came from.
#
# Or the budget's Cash (`account_type` "cash", no connection): its
# transactions are typed in by people (CashEntry). One per budget, made
# the first time someone adds cash.
class BankAccount < ApplicationRecord
  belongs_to :budget
  belongs_to :mercury_connection, optional: true
  belongs_to :plaid_connection, optional: true
  has_many :bank_transactions, dependent: :destroy

  scope :counted, -> { where(included: true) }
  scope :in_display_order, -> { order(:account_type, :name, :id) }

  validates :name, presence: true
  validates :account_type, inclusion: { in: %w[deposit credit cash] }
  validates :connection, presence: true, unless: :cash?

  # Whichever brought it in (BankConnection); nil for cash.
  def connection = mercury_connection || plaid_connection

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
