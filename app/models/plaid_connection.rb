# One sign-in at a bank other than Mercury, made in Plaid Link (Plaid calls
# it an Item), on one budget. It brings in its accounts and transactions
# through PlaidImport. The access token is encrypted at rest, never sent to
# the browser, and only ever sent to Plaid.
#
# Plaid charges for an Item every month until it's told to forget it, so
# however a connection goes (disconnected, or its whole budget deleted),
# PlaidForgetJob tells it.
class PlaidConnection < ApplicationRecord
  include BankConnection

  TOKEN_LOST = "This connection couldn't be read after a restore. Connect it again to carry on.".freeze
  # In front of the ids of transactions from before a bank was connected
  # again: Plaid gives the same ones new ids, and PlaidImport pairs them up.
  RELINKED = "relinked-".freeze

  encrypts :access_token

  validates :item_id, presence: true, uniqueness: true
  validates :access_token, presence: true, on: :create

  # The ones a refresh can read: none while the server has no Plaid keys.
  scope :readable, -> { AppSettings.plaid_configured? ? where.not(access_token: nil) : none }

  after_destroy_commit { PlaidForgetJob.forget(access_token) if access_token }

  def client = Plaid::Client.new(access_token)
  def importer = PlaidImport.new(self)
  def alert_id = "plaid-#{id}"
  def bank_name = institution_name
  def label = name
  def token? = access_token.present?

  # The bank wants its person again, or wouldn't let Plaid in.
  def record_sign_in_needed!(message)
    record_failure!(message)
    update_columns(needs_sign_in: true)
  end

  # Plaid has no such Item any more: only connecting it again helps.
  def record_gone!(message)
    record_failure!(message)
    update_columns(access_token: nil, needs_sign_in: false)
  end

  # Connected again as a new Item. Its accounts and transactions stay, to be
  # matched to the new ids as they're read (PlaidImport).
  def relink!(access_token:, item_id:)
    transaction do
      BankTransaction.where(bank_account: bank_accounts).where.not("mercury_id LIKE ?", "#{RELINKED}%")
                     .update_all([ "mercury_id = ? || mercury_id", RELINKED ])
      update!(access_token: access_token, item_id: item_id, sync_cursor: nil, needs_sign_in: false, failed_at: nil, last_error: nil)
    end
  end
end
