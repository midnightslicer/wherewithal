# The month: the tray of transactions waiting to be sorted, and every
# category with what's planned and what's gone so far. Dragging a
# transaction from the tray onto a category files it (FilingsController).
# ?month=2026-11 looks back at another month; one to come has nothing to
# sort, so it's the Plan page.
class HomeController < ApplicationController
  include BudgetScoped

  TRAY_SIZE = 60

  def show
    month = month_param
    return redirect_to(plan_path(month: helpers.month_param(month))) if month.beginning_of_month > Date.current

    @plan = current_budget.plan(month)
    @tray = current_budget.unsorted_transactions.includes(:bank_account, :slices).limit(TRAY_SIZE).to_a
    mixed = current_budget.mixed_payees.pluck(:match).to_set
    @tray.each { |transaction| transaction.mixed_payee_matches = mixed }
    @tray_total = @tray.size < TRAY_SIZE ? @tray.size : current_budget.unsorted_transactions.count
    @refresh = current_budget.refresh
    @connections = current_budget.mercury_connections.to_a
  end

  private

  def month_param
    # Four digits: planning up to the year 200000 would tie the server up.
    Date.strptime(params[:month].to_s[/\A\d{4}-\d{1,2}\z/].to_s, "%Y-%m")
  rescue Date::Error
    Date.current
  end
end
