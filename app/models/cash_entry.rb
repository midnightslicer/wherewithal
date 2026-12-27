# Typing in a cash transaction: what it was, how much, when, and where it
# goes. Saved on the budget's Cash account (BankAccount.cash_for) and filed
# at once, so it counts in its month like any other transaction. Cash from
# an ATM is a transfer (out of checking, into Cash), so only the spending
# typed in here counts.
class CashEntry
  include ActiveModel::Model
  include ActiveModel::Attributes

  attribute :payee, :string
  attribute :amount, :string
  attribute :direction, :string, default: "out" # "out" (spent) or "in" (received)
  attribute :occurred_on, :date
  attribute :to, :string                        # BankTransaction#filed_to, or "" (the tray)
  attribute :note, :string

  validates :payee, presence: { message: "can't be blank (what was it for?)" }, length: { maximum: 200 }
  validates :direction, inclusion: { in: %w[out in] }
  validates :occurred_on, presence: { message: "isn't a date we can read" }
  validates :note, length: { maximum: 500 }
  validate :amount_readable, :date_sensible, :place_known

  attr_reader :transaction

  def self.from(transaction)
    new(budget: transaction.budget, transaction: transaction, payee: transaction.counterparty_name,
        amount: Money.format_plain(transaction.amount_cents.abs), direction: transaction.amount_cents.negative? ? "out" : "in",
        occurred_on: transaction.occurred_on, note: transaction.note,
        to: transaction.filed_to.to_s)
  end

  def initialize(budget:, transaction: nil, **attributes)
    @budget = budget
    @transaction = transaction
    super(**attributes)
    self.occurred_on ||= Date.current
  end

  def persisted? = transaction.present?

  # `via`: "agent" when it came through the API, and `agent` its name.
  def save(by:, via: "person", agent: nil)
    return false unless valid?

    BankTransaction.transaction do
      @transaction ||= @budget.bank_transactions.new(bank_account: BankAccount.cash_for(@budget), mercury_id: "cash-#{SecureRandom.uuid}",
                                                     status: "sent", kind: "cash", entered_by: by,
                                                     entered_by_agent: agent)
      noon = occurred_on.in_time_zone(@budget.zone || Time.zone).change(hour: 12)
      @transaction.unfile! if @transaction.persisted? && @transaction.filed_as.present?
      @transaction.update!(counterparty_name: payee.squish, amount_cents: direction == "out" ? -cents : cents,
                           occurred_on: occurred_on, occurred_at: noon, posted_at: noon, note: note.to_s.strip.presence)
      as, target = place
      as ? @transaction.file!(as: as, category: (target if as == "category"), income_from: (target if as == "income"), by: by, via: via, agent: agent) : @transaction.unfile!
    end
    true
  end

  private

  def cents = Money.parse(amount)

  # [filed_as, category or income source or :other], or [nil, nil] for the tray.
  def place
    kind, id = to.to_s.split("-", 2)
    case kind
    when "category" then [ "category", @budget.categories.find_by(id: id) ]
    when "income" then [ "income", id == "other" ? :other : (@budget.income_sources.find_by(id: id) if id) ]
    when "transfer" then [ kind, nil ]
    else [ nil, nil ]
    end
  end

  def amount_readable
    value = cents
    errors.add(:amount, "isn't an amount we can read (try 12 or $12.50)") if value.nil?
    errors.add(:amount, "must be more than $0") if value && !value.positive?
    errors.add(:amount, "is too big") if value && value >= 100_000_000_00
  end

  def date_sensible
    return if occurred_on.nil?

    errors.add(:occurred_on, "can't be in the future") if occurred_on > Date.current
    errors.add(:occurred_on, "is too long ago") if occurred_on < Date.current << 24
  end

  def place_known
    kind, id = to.to_s.split("-", 2)
    errors.add(:to, "isn't a category on this budget") if kind == "category" && place.last.nil?
    errors.add(:to, "isn't income on this budget") if kind == "income" && id && place.last.nil?
  end
end
