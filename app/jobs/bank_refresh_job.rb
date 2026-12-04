# Bank refreshes off the request (BankRefresh).
#
#   BankRefreshJob.perform_later                    # every budget that's due (config/recurring.yml)
#   BankRefreshJob.perform_later(budget.id, early: true)  # someone tapped Refresh
class BankRefreshJob < ApplicationJob
  queue_as :default

  def perform(budget_id = nil, early: false)
    if budget_id
      budget = Budget.find_by(id: budget_id) or return
      early ? budget.refresh.early! : budget.refresh.automatic!
    else
      BankRefresh.due.find_each { |budget| budget.refresh.automatic! }
    end
  end
end
