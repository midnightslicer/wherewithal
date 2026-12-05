# The month: the tray of transactions waiting to be sorted, and every
# category with what's planned and what's gone so far. Dragging a
# transaction from the tray onto a category files it (FilingsController).
# ?month=2026-11 looks back at another month.
class HomeController < ApplicationController
  include BudgetScoped

  def show
    @plan = current_budget.plan(month_param)
    @tray = current_budget.unsorted_transactions.includes(:bank_account).limit(60).to_a
    @tray_total = current_budget.unsorted_transactions.count
    @refresh = current_budget.refresh
    @connections = current_budget.mercury_connections.to_a
    # "Remember for next time" stays as it was last set (filing_controller.js keeps the cookie).
    @remember = cookies[:filing_remember] != "0"
  end

  private

  def month_param
    Date.strptime(params[:month].to_s, "%Y-%m")
  rescue Date::Error
    Date.current
  end
end
