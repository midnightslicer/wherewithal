# What a budget's members hear about after a bank refresh, through Notifier
# (each person's own push/email choices):
#
# - new transactions waiting in the tray ("3 new transactions to sort"),
# - a category that went over its plan this month (once per category per
#   month: AlertSent),
# - a connection that stopped working (at most once a day while it does).
class BudgetAlerts
  def initialize(budget)
    @budget = budget
  end

  def after_import(fresh, failures: [])
    tell_unsorted(fresh)
    tell_over_plan if fresh.any?(&:sorted?)
    failures.each { |import| tell_failure(import) }
  end

  # After someone files something by hand (or their agent does).
  def after_filing
    tell_over_plan
  end

  private

  def tell_unsorted(fresh)
    waiting = fresh.select { |transaction| !transaction.sorted? && transaction.bank_account.included? && !transaction.void? }
    return if waiting.empty?

    title =
      if waiting.one?
        transaction = waiting.first
        "#{transaction.payee}: #{format_money(transaction.amount_cents)} is waiting to be sorted"
      else
        "#{waiting.size} new transactions to sort"
      end
    @budget.notify_members(category: "new_transactions", title: title, path: "/", tag: "sort-#{@budget.id}")
  end

  def tell_over_plan
    plan = @budget.plan
    plan.lines.select { _1.in_plan? && _1.over? }.each do |line|
      next unless line.planned_cents.positive? || line.spent_cents.positive?
      next unless AlertSent.claim(@budget, "over:#{line.category.id}:#{plan.month.strftime('%Y-%m')}")

      @budget.notify_members(category: "over_plan", title: "#{line.category.name} is over the plan for #{plan.month.strftime('%B')}",
                             body: "#{format_money(line.spent_cents)} spent of #{format_money(line.available_cents)}.",
                             path: "/", tag: "over-#{line.category.id}")
    end
  end

  def tell_failure(import)
    connection = import.connection
    return unless AlertSent.claim(@budget, "failing:#{connection.alert_id}:#{connection.failed_at.to_i / 1.day.to_i}")

    @budget.notify_members(category: "bank_problems", title: "#{connection.label} couldn't be read",
                           body: import.error, path: "/banks", tag: "bank-#{connection.alert_id}")
  end

  def format_money(cents)
    ActiveSupport::NumberHelper.number_to_currency(cents.abs / 100.0)
  end
end
