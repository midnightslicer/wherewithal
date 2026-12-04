# One Mercury login's API token, on one budget. A budget can have several
# (Mercury Personal and a business, say); each brings in its accounts and
# their transactions (MercuryImport). The token is encrypted at rest, never
# shown again after it's saved, and only ever sent to Mercury.
class MercuryConnection < ApplicationRecord
  ENVIRONMENTS = %w[production sandbox].freeze
  TOKEN_LOST = "This token couldn't be read after a restore. Paste it again to reconnect.".freeze

  belongs_to :budget
  belongs_to :added_by, class_name: "User", optional: true
  has_many :bank_accounts, dependent: :destroy

  encrypts :api_token

  validates :name, presence: true, length: { maximum: 60 }
  validates :api_token, presence: true, length: { maximum: 500 }, on: :create
  validates :environment, inclusion: { in: ENVIRONMENTS }

  normalizes :api_token, with: ->(token) { token.strip }

  def client
    Mercury::Client.new(api_token, environment: environment)
  end

  def failing?
    failed_at.present?
  end

  def token?
    api_token.present?
  end

  def personal?
    organization_kind == "personal"
  end

  # What the Banks page calls it: "Personal", "Acme LLC".
  def label
    organization_name.presence || name
  end

  def record_failure!(message)
    update_columns(failed_at: Time.current, last_error: message.to_s.truncate(250))
  end

  def replace_token!(token)
    update!(api_token: token, failed_at: nil, last_error: nil)
  end
end
