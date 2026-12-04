# When a budget's Mercury accounts are read again, so nobody gets us
# rate limited (Mercury doesn't publish its limits for these endpoints):
#
# - Automatically every two hours (BankRefreshJob checks every few minutes
#   which budgets are due).
# - Once per round, early, when someone taps Refresh. That refresh resets
#   the two-hour clock, and the early refresh comes back only after the
#   next automatic one. So at most two refreshes in any two hours.
# - Adding or fixing a connection reads it at once (that connection only),
#   without spending the early refresh: a new token should show something.
#
# A refresh reads each of the budget's connections in turn
# (MercuryImport); one failing doesn't stop the others.
class BankRefresh
  EVERY = 2.hours
  # A refresh that started this long ago and never finished (the server
  # restarted mid-way) no longer blocks the next one.
  STUCK_AFTER = 10.minutes

  attr_reader :budget

  def initialize(budget)
    @budget = budget
  end

  def self.due
    Budget.where(id: MercuryConnection.where.not(api_token: nil).select(:budget_id))
          .where("synced_at IS NULL OR synced_at <= ?", EVERY.ago)
  end

  def next_automatic_at
    budget.synced_at ? budget.synced_at + EVERY : Time.current
  end

  def early_available?
    budget.manual_refresh_available?
  end

  def running?
    budget.sync_started_at.present? && budget.sync_started_at > STUCK_AFTER.ago
  end

  # The two-hourly one (BankRefreshJob). Gives the early refresh back.
  def automatic!
    run { |claimed| claimed.update_columns(manual_refresh_available: true) }
  end

  # Someone tapped Refresh. Returns a Result saying what happened.
  def early!
    return Result.new(:used, next_automatic_at) unless early_available?

    run { |claimed| claimed.update_columns(manual_refresh_available: false) }
  end

  # One new or repaired connection, now; the clock and the early refresh
  # are left alone.
  def connection!(connection)
    import = MercuryImport.new(connection).run
    after_import([ import ])
    Result.new(import.ok? ? :done : :failed, next_automatic_at, [ import ])
  end

  Result = Data.define(:status, :next_automatic_at, :imports) do
    def initialize(status:, next_automatic_at:, imports: [])
      super
    end

    def ok? = status == :done
    def new_count = imports.sum(&:new_count)
    def errors = imports.reject(&:ok?).map(&:error)
  end

  private

  # Claims the budget (so two refreshes can't run at once), reads every
  # connection, then records the time. `before` runs on the claimed row.
  def run
    now = Time.current
    claimed = Budget.where(id: budget.id)
                    .where("sync_started_at IS NULL OR sync_started_at <= ?", STUCK_AFTER.ago)
                    .update_all(sync_started_at: now)
    return Result.new(:running, next_automatic_at) unless claimed == 1

    budget.reload
    yield budget
    imports = budget.mercury_connections.where.not(api_token: nil).map { |connection| MercuryImport.new(connection).run }
    failed = imports.reject(&:ok?)
    budget.update_columns(synced_at: Time.current, sync_started_at: nil,
                          sync_error: failed.map(&:error).join(" ").presence)
    after_import(imports)
    Result.new(failed.empty? || failed.size < imports.size ? :done : :failed, next_automatic_at, imports)
  ensure
    budget.update_columns(sync_started_at: nil) if claimed == 1 && budget.sync_started_at
  end

  def after_import(imports)
    fresh = imports.flat_map(&:new_transactions)
    BudgetAlerts.new(budget).after_import(fresh, failures: imports.reject(&:ok?))
    budget.broadcast_refresh
    # Let the assistant have a go at what the rules didn't file.
    if budget.assistant_sorts_new? && Assistant.available_for?(budget) && fresh.any? { !_1.reload.sorted? }
      AssistantSortJob.perform_later(budget.id)
    end
  end
end
