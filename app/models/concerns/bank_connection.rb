# What a budget's ways into its banks have in common: MercuryConnection (an
# API token) and PlaidConnection (every other bank). Each brings in accounts
# and transactions through its own `importer`, and remembers whether the last
# read worked.
module BankConnection
  extend ActiveSupport::Concern

  included do
    belongs_to :budget
    belongs_to :added_by, class_name: "User", optional: true
    has_many :bank_accounts, dependent: :destroy

    validates :name, presence: true, length: { maximum: 60 }
  end

  def failing?
    failed_at.present?
  end

  def record_failure!(message)
    update_columns(failed_at: Time.current, last_error: message.to_s.truncate(250))
  end
end
