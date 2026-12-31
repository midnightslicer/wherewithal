# Reads one Plaid connection: whether its bank still lets Plaid in, its
# accounts and their balances, and every transaction added, changed or
# removed since the last read (Plaid's cursor). The cursor is saved in the
# same database transaction as what it brought, so a read that fails half
# way is simply read again.
#
# What Plaid does differently from Mercury:
#
# - Amounts are positive for money out; the app keeps negative. A card's
#   balance is positive when it's owed; the app keeps that negative too.
# - A pending charge posts as a new transaction, naming the pending one's id,
#   and the pending one is removed. Here it stays the same row, with its new
#   id, so its filing, parts and notes stay and it counts once.
# - Removed ones are kept as "cancelled", which don't count (as Mercury's
#   are), so one whose posted half only turns up later is still there for it.
# - A bank connected again (PlaidConnection#relink!) has new ids for
#   everything: accounts are matched by type and last four, transactions by
#   account, amount, date and payee.
#
# Only US dollar checking, savings and card accounts are read.
class PlaidImport
  ACCOUNT_TYPES = { "depository" => "deposit", "credit" => "credit" }.freeze
  # Signing in again in Plaid Link is what fixes these.
  SIGN_IN = %w[ITEM_LOGIN_REQUIRED INVALID_CREDENTIALS INSUFFICIENT_CREDENTIALS INVALID_MFA INVALID_UPDATED_USERNAME
               ITEM_LOCKED USER_SETUP_REQUIRED PASSWORD_RESET_REQUIRED MANUAL_VERIFICATION_REQUIRED ACCESS_NOT_GRANTED
               NO_ACCOUNTS USER_PERMISSION_REVOKED].freeze
  GONE = %w[ITEM_NOT_FOUND ITEM_CONCURRENTLY_DELETED].freeze

  attr_reader :connection, :new_transactions, :error, :already_here

  def initialize(connection)
    @connection = connection
    @budget = connection.budget
    @new_transactions = []
    @posted = []
    @already_here = [] # accounts another connection already reads: left out of the budget
  end

  def ok? = error.nil?
  def new_count = new_transactions.size
  # Plaid has fetched all the history it was asked for (it takes a few
  # minutes after connecting: PlaidCatchUpJob).
  def complete? = @complete

  def run
    client = connection.client
    learn_item(client.item)
    account_rows = client.accounts
    started_at = connection.sync_cursor
    changes = client.transaction_changes(started_at)
    save(account_rows, changes, started_at)
    file_new
    self
  rescue Plaid::Client::Error => error
    fail_with(error)
  rescue ActiveRecord::RecordNotFound
    self # disconnected while it was being read
  end

  private

  def fail_with(error)
    label = connection.label
    if SIGN_IN.include?(error.code)
      @error = "#{label} wants you to sign in again before it shares anything new. Nothing that's here has changed."
      connection.record_sign_in_needed!(@error)
    elsif GONE.include?(error.code)
      @error = "#{label} isn't connected any more. Connect it again on the Banks page; what's here stays."
      connection.record_gone!(@error)
    else
      @error = "#{label} couldn't be read: #{reason(error)}"
      connection.record_failure!(@error)
    end
    Rails.logger.warn("Plaid import failed for connection #{connection.id}: #{error.code || error.message}")
    self
  end

  def reason(error)
    case error.code
    when /\AINSTITUTION_/ then "the bank isn't answering Plaid right now. It'll try again at the next refresh."
    when /_LIMIT\z/ then "Plaid asked us to slow down. It'll try again at the next refresh."
    when "INVALID_API_KEYS" then "Plaid didn't accept this server's keys. Whoever runs the server can check them in Admin > Settings."
    else error.message
    end
  end

  def learn_item(item)
    bank = item["institution_name"].to_s.first(60).presence
    if bank && connection.institution_name.nil?
      connection.update_columns(name: bank, institution_name: bank, institution_id: item["institution_id"])
    end
    return unless (problem = item["error"])

    raise Plaid::Client::Error.new(problem["display_message"].presence || "Plaid turned that down.", code: problem["error_code"])
  end

  def save(account_rows, changes, started_at)
    item_id = connection.item_id
    PlaidConnection.transaction do
      connection.lock!
      # Another read of it (someone tapped Refresh) saved these changes first.
      raise ActiveRecord::Rollback unless connection.sync_cursor == started_at && connection.item_id == item_id

      @accounts = import_accounts(account_rows)
      changes.pages.each { |page| import_page(page) }
      @complete = changes.complete
      drop_relinked_pending if complete?
      # Came and went within one read: never anything to show.
      gone, @new_transactions = @new_transactions.partition(&:void?)
      gone.each(&:destroy!)
      connection.update_columns(sync_cursor: changes.cursor, synced_at: Time.current, failed_at: nil, last_error: nil, needs_sign_in: false)
    end
  end

  # { plaid account id => BankAccount }
  def import_accounts(rows)
    existing = connection.bank_accounts.index_by(&:mercury_id)
    wanted, others = rows.partition { |row| ACCOUNT_TYPES.key?(row["type"]) && dollars?(row["balances"]) }
    @not_read = others.to_set { _1["account_id"] }
    listed = rows.map { _1["account_id"] }

    wanted.each do |row|
      id, type, last_four = row["account_id"], ACCOUNT_TYPES.fetch(row["type"]), row["mask"].presence
      account = existing[id]
      if account.nil? && (known = under_an_old_id(existing.except(*listed).values, row, type, last_four))
        existing.delete(known.mercury_id)
        account = known
      end
      account ||= new_account(type, last_four)
      balances = row["balances"] || {}
      current = Money.from_dollars(balances["current"])
      account.update!(mercury_id: id, name: row["name"].presence || "Account", kind: row["subtype"], account_type: type, last_four: last_four,
                      current_balance_cents: type == "credit" && current ? -current : current,
                      available_balance_cents: Money.from_dollars(balances["available"]))
      existing[id] = account
    end
    existing
  end

  # Plaid can give an account a new id, and always does when a bank is
  # connected again.
  def under_an_old_id(accounts, row, type, last_four)
    same = accounts.select { _1.account_type == type && _1.last_four == last_four }
    same.one? ? same.first : same.find { _1.name == row["name"] }
  end

  # An account two connections read (a joint account, with each person's own
  # sign-in) would count twice, so the second starts left out.
  def new_account(type, last_four)
    account = connection.bank_accounts.new(budget: @budget)
    twin = last_four && @budget.bank_accounts.includes(:mercury_connection, :plaid_connection)
                               .where(last_four: last_four, account_type: type).find { same_bank?(_1.connection) }
    if twin
      account.included = false
      @already_here << account
    end
    account
  end

  def same_bank?(other)
    return false if other == connection
    return connection.institution_name.to_s.match?(/\Amercury\b/i) if other.is_a?(MercuryConnection)

    connection.institution_id.present? && other.institution_id == connection.institution_id
  end

  def import_page(page)
    rows = page.fetch("added", []) + page.fetch("modified", [])
    rows.reject! { |row| @not_read.include?(row["account_id"]) || !dollars?(row) }
    removed = page.fetch("removed", []).map { _1["transaction_id"] }
    ids = rows.flat_map { [ _1["transaction_id"], _1["pending_transaction_id"] ] }.compact + removed
    @known = @budget.bank_transactions.where(mercury_id: ids).includes(slices: :category).index_by(&:mercury_id)
                    .merge(@new_transactions.index_by(&:mercury_id)) # the same objects, so what a later page says reaches them

    rows.each { |row| import_transaction(row) }
    removed.each { |id| cancel(@known[id]) }
  end

  def import_transaction(row)
    id, pending_id = row["transaction_id"], row["pending_transaction_id"]
    account = @accounts[row["account_id"]] ||= connection.bank_accounts.create!(budget: @budget, mercury_id: row["account_id"], name: "Other account")
    attributes = attributes_from(row).merge(mercury_id: id, bank_account: account)

    if (transaction = @known[id])
      transaction.update_from_bank!(attributes)
      cancel(@known[pending_id]) # both are here: only the posted one counts
    elsif (transaction = @known.delete(pending_id) || from_before_relinking(attributes))
      transaction.update_from_bank!(attributes)
      @posted << transaction
    else
      transaction = @budget.bank_transactions.create!(attributes)
      @new_transactions << transaction
    end
    @known[id] = transaction
  end

  def attributes_from(row)
    date = begin
      Date.iso8601(row["date"])
    rescue Date::Error
      raise Plaid::Client::Error, "Plaid sent a date we couldn't read."
    end
    noon = date.in_time_zone(@budget.zone || Time.zone).change(hour: 12)
    amount = Money.from_dollars(row["amount"]) or raise Plaid::Client::Error, "Plaid sent an amount we couldn't read."
    {
      amount_cents: -amount, status: row["pending"] ? "pending" : "sent",
      counterparty_name: (row["merchant_name"].presence || row["name"]).to_s.first(200).presence,
      bank_description: (row["original_description"].presence || row["name"]).to_s.first(200).presence,
      mercury_category: row.dig("personal_finance_category", "detailed"),
      occurred_on: date, occurred_at: noon, posted_at: (noon unless row["pending"])
    }
  end

  # The same transaction from before the bank was connected again.
  def from_before_relinking(attributes)
    @relinked = relinked.exists? if @relinked.nil?
    return unless @relinked

    date, payee = attributes.values_at(:occurred_on, :counterparty_name)
    relinked.where(bank_account: attributes[:bank_account], amount_cents: attributes[:amount_cents], occurred_on: (date - 14)..(date + 5))
            .select { |old| old.occurred_on == date || (old.payee == payee && (old.pending? || old.occurred_on >= date - 5)) }
            .min_by { |old| [ (old.occurred_on - date).abs, old.payee == payee ? 0 : 1 ] }
  end

  def relinked
    @budget.bank_transactions.where(bank_account: connection.bank_accounts).where("mercury_id LIKE ?", "#{PlaidConnection::RELINKED}%")
  end

  # Still pending under its old id once all the history is in: what it became
  # is here under another amount.
  def drop_relinked_pending
    relinked.where(status: "pending").find_each { cancel(_1) }
  end

  def cancel(transaction)
    transaction&.update!(status: "cancelled")
  end

  # Rules and transfers for what's new, and for what was waiting in the tray
  # and has now posted (its payee is often only clear then).
  def file_new
    waiting = @posted.select { |transaction| !transaction.sorted? && transaction.slices.empty? }
    countable = (@new_transactions | waiting).select { |transaction| transaction.bank_account.included? && !transaction.void? }
    FilingRule.apply(@budget, countable)
    TransferMatch.apply(@budget, countable)
  end

  # Plaid names one kind of currency code or the other, never both.
  # No balances at all says nothing against it, like no currency code.
  def dollars?(row) = row.nil? || row["iso_currency_code"] == "USD" || row.values_at("iso_currency_code", "unofficial_currency_code").none?
end
