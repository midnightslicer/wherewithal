# The family noun. Everyone on a budget shares its bank accounts, its plan
# (income and categories) and its transactions; nobody else ever sees any
# of it (the one rule, AGENTS.md). A person can be on several budgets
# (their own and a business one, say) and switches between them.
class Budget < ApplicationRecord
  has_many :budget_memberships, dependent: :destroy
  has_many :users, through: :budget_memberships
  has_many :invitations, dependent: :destroy
  has_many :mixed_payees, dependent: :delete_all
  # Transactions go before the accounts and categories they point at.
  has_many :bank_transactions, dependent: :destroy
  has_many :transaction_slices, through: :bank_transactions, source: :slices
  has_many :filing_rules, dependent: :delete_all
  has_many :api_keys, dependent: :delete_all
  has_many :bank_accounts, dependent: :delete_all
  has_many :mercury_connections, dependent: :destroy
  has_many :plaid_connections, dependent: :destroy
  has_many :income_sources, -> { order(:position, :id) }, dependent: :delete_all, inverse_of: :budget
  has_many :month_incomes, dependent: :delete_all
  # `categories` are the ones in use; removing one with transactions
  # archives it so they keep their name. `all_categories` include those.
  has_many :all_categories, class_name: "Category", dependent: :delete_all
  has_many :categories, -> { where(archived_at: nil).order(:position, :id) }, inverse_of: :budget

  # Its name or time zone changed: open pages show it.
  after_update_commit :broadcast_refresh

  validates :name, presence: true, length: { maximum: 80 }
  validate :time_zone_is_known

  normalizes :time_zone, with: ->(zone) { zone.strip.presence }

  belongs_to :started_by, class_name: "User", optional: true, inverse_of: :started_budgets

  # Whoever starts a budget can bring up to 20 more people onto it.
  # Open invitations hold a place, so the cap can't be passed by inviting
  # many at once.
  MAX_PEOPLE = 21

  def places_taken
    budget_memberships.count + invitations.where(accepted_at: nil).where("expires_at > ?", Time.current).count
  end

  def places_left = [ MAX_PEOPLE - places_taken, 0 ].max
  def full? = places_left.zero?

  # Members sorted by display name.
  def members_by_name
    users.by_name
  end

  # Asks every open page subscribed to `turbo_stream_from budget, :members`
  # to re-fetch itself; they morph in place. Debounced, so a sync that
  # brings in 40 transactions is one refresh.
  def broadcast_refresh
    Turbo::StreamsChannel.broadcast_refresh_later_to(self, :members)
  rescue StandardError => error
    Rails.logger.warn("Live refresh failed for budget #{id}: #{error.class}: #{error.message}")
  end

  # The budget's clock (an ActiveSupport::TimeZone), or nil until set.
  def zone
    ActiveSupport::TimeZone[time_zone] if time_zone
  end

  # Tells every member, through Notifier (each person's own settings).
  def notify_members(except: nil, **note)
    users.where.not(id: except&.id).find_each do |member|
      Notifier.notify(member, budget: self, **note)
    end
  end

  def plan(month = Date.current.beginning_of_month)
    MonthPlan.new(self, month)
  end

  # Some income varies (contract work): the plan then fits itself to each
  # month's income instead of assuming the same paycheck (MonthPlan).
  def income_varies?
    income_sources.any?(&:varies?)
  end

  # What was filed as income in `month`, or nil when the bank has nothing
  # from that far back (so there's no month to go on).
  def income_received_in(month)
    month = month.to_date.beginning_of_month
    income_received_by_month([ month ])[month]
  end

  # The same for several months in one go: { month => cents }, without the
  # months the bank has nothing for.
  def income_received_by_month(months)
    first = first_transaction_on or return {}
    months = months.select { |month| first <= month.end_of_month }
    months.empty? ? {} : received_in(months)
  end

  # The months before `month` (up to `count`, oldest first) that the bank
  # has history for, with what came in: [[Date, cents], …].
  def income_history(before: Date.current, count: 6)
    first = first_transaction_on or return []
    start = before.to_date.beginning_of_month
    # Only months the bank's history covers (near enough) from the start: a
    # month whose first transaction is on the 31st would show as $0.
    months = (1..count).map { |back| start << back }.select { |month| first < month + 7 }.reverse
    months.empty? ? [] : received_in(months).to_a
  end

  def unsorted_transactions
    bank_transactions.unsorted.counted.newest_first
  end

  # Every way into its banks, Mercury's and Plaid's (BankConnection).
  def bank_connections
    mercury_connections.to_a + plaid_connections.to_a
  end

  def refresh
    BankRefresh.new(self)
  end

  private

  # Month => cents filed as income in it, for the first days of some months.
  def received_in(months)
    received = bank_transactions.counted.where(filed_as: "income", occurred_on: months.min..months.max.end_of_month)
                                .group(Arel.sql("strftime('%Y-%m', occurred_on)")).sum(:amount_cents)
    months.to_h { |month| [ month, received.fetch(month.strftime("%Y-%m"), 0) ] }
  end

  def first_transaction_on
    bank_transactions.counted.minimum(:occurred_on)
  end

  def time_zone_is_known
    errors.add(:time_zone, "isn't a time zone we know") if time_zone && zone.nil?
  end
end
