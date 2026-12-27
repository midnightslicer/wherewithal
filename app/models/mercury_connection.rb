# One Mercury login's API token, on one budget. A budget can have several
# (Mercury Personal and a business, say); each brings in its accounts and
# their transactions (MercuryImport). The token is encrypted at rest, never
# shown again after it's saved, and only ever sent to Mercury.
class MercuryConnection < ApplicationRecord
  include BankConnection

  ENVIRONMENTS = %w[production sandbox].freeze
  TOKEN_LOST = "This token couldn't be read after a restore. Paste it again to reconnect.".freeze

  encrypts :api_token

  validates :api_token, presence: true, length: { maximum: 500 }, on: :create
  validates :environment, inclusion: { in: ENVIRONMENTS }

  normalizes :api_token, with: ->(token) { token.strip }

  # The ones a refresh can read.
  scope :readable, -> { where.not(api_token: nil) }

  def client
    Mercury::Client.new(api_token, environment: environment)
  end

  def importer = MercuryImport.new(self)

  # Tells its alerts from another connection's (BudgetAlerts).
  def alert_id = id.to_s

  # What a transfer to or from it is likely to name (TransferMatch).
  def bank_name = "Mercury"

  def token?
    api_token.present?
  end

  def personal?
    organization_kind == "personal"
  end

  # What people see it called, next to other banks: "Mercury Personal",
  # "Mercury Acme LLC".
  def label
    own = organization_name.presence || name
    own.match?(/\bmercury\b/i) ? own : "Mercury #{own}"
  end

  def replace_token!(token)
    update!(api_token: token, failed_at: nil, last_error: nil)
  end
end
