# The Refresh button: one early bank refresh per two-hour round
# (BankRefresh). It runs in the background; the page updates itself when
# it's done (Budget#broadcast_refresh).
class RefreshesController < ApplicationController
  include BudgetScoped

  def create
    refresh = current_budget.refresh
    if refresh.running?
      redirect_back_or_to root_path, notice: "Already refreshing. The page updates when it's done."
    elsif !refresh.early_available?
      redirect_back_or_to root_path, alert: "You've used this round's early refresh. The next one is automatic, " \
                                            "#{helpers.refresh_time(refresh.next_automatic_at)}; you can refresh early again after it."
    elsif current_budget.mercury_connections.none?
      redirect_to bank_accounts_path, alert: "Connect a Mercury account first. There's nothing to refresh yet."
    else
      BankRefreshJob.perform_later(current_budget.id, early: true)
      redirect_back_or_to root_path, notice: "Refreshing from Mercury. The page updates when it's done. " \
                                             "The next refresh is then automatic, two hours later."
    end
  end
end
