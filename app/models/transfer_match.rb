# Money moving between a budget's own accounts arrives as two transactions:
# out of one and into the other. A Mercury credit card's autopay, for one,
# is "Mercury Credit" -$21.03 on checking and "Mercury Checking ••9542"
# +$21.03 on the card, often daily. Pairs like that are filed as transfers
# on arrival (MercuryImport, PlaidImport), marked "by rule", so they never
# wait in the tray. A pair is: opposite amounts, on two different accounts of
# this budget, within a few days, and something saying it's a transfer:
#
# - one side names the other party as one of the budget's own accounts (or
#   one of Mercury's own: Mercury Checking, Savings, Credit, Treasury);
# - for banks read through Plaid, which mostly name neither: Plaid calls both
#   sides transfers, or one side a card payment (into a card, out of an
#   account that isn't one); or one side names the other's bank ("MERCURY
#   ACH", "Chase") and isn't a purchase.
#
# A refund that merely matches a charge's amount names a shop, so it isn't
# taken for a transfer. When in doubt both wait in the tray: a wrong filing
# is worse than none.
class TransferMatch
  WINDOW = 3
  # Between two banks, over a weekend.
  PLAID_WINDOW = 5
  MERCURY_ACCOUNT = /\Amercury (checking|savings|credit|treasury)\b/i
  # Plaid's categories (personal_finance_category.detailed).
  CARD_PAYMENT = "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT".freeze
  TRANSFER = /\ATRANSFER_(IN|OUT)_(ACCOUNT_TRANSFER|SAVINGS)\z/

  def self.apply(budget, transactions) = new(budget).apply(transactions)

  def initialize(budget)
    @budget = budget
    @accounts = budget.bank_accounts.includes(:mercury_connection, :plaid_connection).index_by(&:id)
  end

  # Files the pairs among `transactions` (and their other halves, which may
  # have come earlier). Returns how many transactions it filed.
  def apply(transactions)
    filed = 0
    transactions.each do |transaction|
      next if transaction.sorted? || transaction.void? || transaction.amount_cents.zero?

      other = other_half(transaction) or next
      [ transaction, other ].each { _1.file!(as: "transfer", by: nil, via: "rule") }
      filed += 2
    end
    filed
  end

  private

  def other_half(transaction)
    candidates = @budget.bank_transactions.unsorted.where.not(status: BankTransaction::VOID)
                        .where(amount_cents: -transaction.amount_cents)
                        .where.not(id: transaction.id).where.not(bank_account_id: transaction.bank_account_id)
                        .where(occurred_on: (transaction.occurred_on - PLAID_WINDOW)..(transaction.occurred_on + PLAID_WINDOW))
    candidates.to_a.select { |other| near?(transaction, other) && transfer?(transaction, other) }
              .min_by { |other| days_apart(transaction, other) }
  end

  def near?(one, other)
    days_apart(one, other) <= (plaid?(one) || plaid?(other) ? PLAID_WINDOW : WINDOW)
  end

  def days_apart(one, other) = (other.occurred_on - one.occurred_on).abs

  def transfer?(one, other)
    return true if own_account?(one) || own_account?(other)
    return false unless plaid?(one) || plaid?(other)

    (called_transfer?(one) && called_transfer?(other)) || card_payment?(one, other) ||
      names_bank_of?(one, other) || names_bank_of?(other, one)
  end

  # The other party is one of the budget's accounts, or Mercury's own.
  def own_account?(transaction)
    name = transaction.counterparty_name.to_s.squish
    return false if name.blank?
    return true if name.match?(MERCURY_ACCOUNT)

    @accounts.each_value.any? do |account|
      [ account.name, account.nickname, account.label ].compact_blank.any? { |own| name.casecmp?(own) } ||
        # Plaid can give as few as two digits, which any shop's name might end in.
        (account.last_four.to_s.length == 4 && name.end_with?(account.last_four))
    end
  end

  def plaid?(transaction) = account(transaction).plaid_connection_id.present?
  def account(transaction) = @accounts.fetch(transaction.bank_account_id) { transaction.bank_account }

  def called_transfer?(transaction) = transaction.mercury_category.to_s.match?(TRANSFER)

  # Into a card and out of an account that isn't one, with Plaid saying of
  # either side that it's a card payment and nothing against it of the other.
  def card_payment?(one, other)
    into, out = [ one, other ].partition(&:money_in?).map(&:first)
    return false unless account(into).credit? && !account(out).credit?

    [ one, other ].any? { _1.mercury_category == CARD_PAYMENT } && moves_money?(one) && moves_money?(other)
  end

  # "MERCURY ACH TRANSFER" at Chase, "Chase" at Mercury.
  def names_bank_of?(transaction, other)
    bank = account(other).connection&.bank_name.to_s.delete_suffix(" Bank")
    return false if bank.length < 3 || !moves_money?(transaction) || !moves_money?(other)

    "#{transaction.counterparty_name} #{transaction.bank_description}".match?(/\b#{Regexp.escape(bank)}\b/i)
  end

  # Not a purchase or a refund, as far as its bank says.
  def moves_money?(transaction)
    return !transaction.kind.to_s.match?(/card/i) unless plaid?(transaction)

    called_transfer?(transaction) || transaction.mercury_category == CARD_PAYMENT
  end
end
