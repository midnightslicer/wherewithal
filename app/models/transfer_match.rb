# Money moving between a budget's own accounts arrives as two transactions:
# out of one and into the other. A Mercury credit card's autopay, for one,
# is "Mercury Credit" -$21.03 on checking and "Mercury Checking ••9542"
# +$21.03 on the card, often daily. Pairs like that are filed as transfers
# on arrival (MercuryImport), marked "by rule", so they never wait in the
# tray. A pair is: opposite amounts, on two different accounts of this
# budget, within WINDOW days, and at least one side naming the other party
# as one of the budget's own accounts (or one of Mercury's own: Mercury
# Checking, Savings, Credit, Treasury). A refund that merely matches a
# charge's amount names a shop, so it isn't taken for a transfer.
class TransferMatch
  WINDOW = 3
  MERCURY_ACCOUNT = /\Amercury (checking|savings|credit|treasury)\b/i

  def self.apply(budget, transactions) = new(budget).apply(transactions)

  def initialize(budget)
    @budget = budget
    @accounts = budget.bank_accounts.to_a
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
                        .where(occurred_on: (transaction.occurred_on - WINDOW)..(transaction.occurred_on + WINDOW))
    candidates.to_a.select { |other| own_account?(transaction) || own_account?(other) }
              .min_by { |other| (other.occurred_on - transaction.occurred_on).abs }
  end

  # The other party is one of the budget's accounts, or Mercury's own.
  def own_account?(transaction)
    name = transaction.counterparty_name.to_s.squish
    return false if name.blank?
    return true if name.match?(MERCURY_ACCOUNT)

    @accounts.any? do |account|
      [ account.name, account.nickname, account.label ].compact_blank.any? { |own| name.casecmp?(own) } ||
        (account.last_four.present? && name.end_with?(account.last_four))
    end
  end
end
