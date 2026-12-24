# Reads one Mercury connection: who it belongs to (personal or business),
# its accounts and their balances, and every transaction since a little
# before the last read (pending ones settle and change; a few days of
# overlap catches them). The first read goes back to the start of last
# month, so the budget opens with a full month to look at.
#
# Transactions are matched on Mercury's id, so reading twice never
# duplicates anything; what changed (status, amount, posted date, note) is
# updated, and how someone filed it is kept. New ones that a FilingRule
# matches are filed on arrival. A handful of requests per read: the
# organization (first time only), accounts, credit accounts, then
# transactions in pages of 500.
class MercuryImport
  OVERLAP = 10.days

  attr_reader :connection, :new_transactions, :error

  def initialize(connection)
    @connection = connection
    @budget = connection.budget
    @new_transactions = []
  end

  def ok? = error.nil?
  def new_count = new_transactions.size

  def run
    client = connection.client
    learn_organization(client) if connection.organization_kind.blank?
    accounts = import_accounts(client)
    import_transactions(client, accounts)
    connection.update_columns(synced_at: Time.current, failed_at: nil, last_error: nil)
    self
  rescue Mercury::Client::Unauthorized
    fail_with("Mercury didn't accept #{connection.label}'s token. It may have been deleted (Mercury removes tokens " \
              "nobody has used for 45 days) or be for the sandbox. Paste a new read-only token to reconnect.")
  rescue Mercury::Client::RateLimited
    fail_with("Mercury asked us to slow down, so #{connection.label} wasn't read this time. It'll try again at the next refresh.")
  rescue Mercury::Client::Error => error
    fail_with("#{connection.label} couldn't be read: #{error.message}")
  end

  private

  def fail_with(message)
    @error = message
    connection.record_failure!(message)
    Rails.logger.warn("Mercury import failed for connection #{connection.id}: #{message}")
    self
  end

  def learn_organization(client)
    organization = client.organization
    default_dba = Array(organization["dbas"]).find { |dba| dba["dbaIsDefault"] }&.fetch("dbaName", nil)
    connection.update_columns(organization_kind: organization["kind"].to_s.presence,
                              organization_name: (default_dba.presence || organization["legalBusinessName"]).to_s.first(120).presence)
  end

  # { mercury id => BankAccount } for everything this connection holds.
  def import_accounts(client)
    existing = connection.bank_accounts.index_by(&:mercury_id)
    client.accounts.each do |row|
      account = existing[row["id"]] ||= connection.bank_accounts.new(budget: @budget, mercury_id: row["id"])
      account.update!(name: row["name"].presence || "Mercury account", nickname: account.nickname || row["nickname"].presence,
                      kind: row["kind"], status: row["status"], account_type: "deposit",
                      last_four: row["accountNumber"].to_s.last(4).presence,
                      current_balance_cents: cents(row["currentBalance"]), available_balance_cents: cents(row["availableBalance"]))
    end
    credit_rows = connection.organization_kind == "personal" ? [] : client.credit_accounts
    credit_rows.each do |row|
      account = existing[row["id"]] ||= connection.bank_accounts.new(budget: @budget, mercury_id: row["id"], name: "Mercury credit")
      # A credit balance is what's owed: shown as money out.
      account.update!(status: row["status"], account_type: "credit", kind: "credit",
                      current_balance_cents: cents(row["currentBalance"])&.then { -_1.abs },
                      available_balance_cents: cents(row["availableBalance"]))
    end
    existing
  end

  def import_transactions(client, accounts)
    since = connection.synced_at ? (connection.synced_at - OVERLAP).to_date : Date.current.prev_month.beginning_of_month
    rows = client.transactions(since: since)
    known = @budget.bank_transactions.where(mercury_id: rows.map { _1["id"] }).includes(slices: :category).index_by(&:mercury_id)
    zone = @budget.zone || Time.zone

    rows.each do |row|
      account = accounts[row["accountId"]] ||= placeholder_account(row["accountId"])
      occurred_at = time(row["postedAt"]) || time(row["createdAt"]) || Time.current
      attributes = {
        bank_account: account, amount_cents: cents(row["amount"]) || 0, status: row["status"].to_s.presence || "sent",
        kind: row["kind"], counterparty_name: (row["counterpartyNickname"].presence || row["counterpartyName"]).to_s.first(200).presence,
        bank_description: row["bankDescription"].to_s.first(200).presence, note: row["note"].to_s.first(500).presence,
        mercury_category: row["mercuryCategory"], occurred_at: occurred_at,
        occurred_on: occurred_at.in_time_zone(zone).to_date, posted_at: time(row["postedAt"])
      }
      if (transaction = known[row["id"]])
        BankTransaction.transaction do
          # Someone may have filed it since `known` was read.
          transaction.reload if attributes[:amount_cents] != transaction.amount_cents
          if attributes[:amount_cents] != transaction.amount_cents && transaction.slices.load.any?
            single = transaction.filed_as == "category" && transaction.slices.size == 1 &&
                     !(attributes[:amount_cents] * transaction.amount_cents).negative?
            if single
              # A tip added when a charge posts: it's still the one category.
              transaction.slices.first.amount_cents = attributes[:amount_cents]
            else
              # A split can't be shared out again without someone: back to the
              # tray, its parts kept as a draft.
              transaction.unfile!
            end
          end
          transaction.update!(attributes)
        end
      else
        @new_transactions << @budget.bank_transactions.create!(attributes.merge(mercury_id: row["id"]))
      end
    end

    countable = @new_transactions.select { |transaction| transaction.bank_account.included? && !transaction.void? }
    FilingRule.apply(@budget, countable)
    TransferMatch.apply(@budget, countable)
  end

  # A transaction on an account the account lists didn't name (Mercury
  # doesn't say whether every kind is listed): kept on an account of its
  # own rather than dropped.
  def placeholder_account(mercury_id)
    connection.bank_accounts.create!(budget: @budget, mercury_id: mercury_id.to_s.presence || SecureRandom.uuid,
                                     name: "Other Mercury account", account_type: "deposit")
  end

  # Mercury sends dollars as JSON numbers (multiples of 0.01).
  def cents(value)
    return nil if value.nil?

    (BigDecimal(value.to_s) * 100).round.to_i
  rescue ArgumentError
    nil
  end

  def time(value)
    Time.iso8601(value.to_s) if value.present?
  rescue ArgumentError
    nil
  end
end
