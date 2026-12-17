# The month: the tray of transactions waiting to be sorted, and every
# category with what's planned and what's gone so far. Dragging a
# transaction from the tray onto a category files it (FilingsController).
# ?month=2026-11 looks back at another month.
class HomeController < ApplicationController
  include BudgetScoped

  def show
    @plan = current_budget.plan(month_param)
    @tray = current_budget.unsorted_transactions.includes(:bank_account, slices: :category).limit(60).to_a
    mixed = current_budget.mixed_payees.pluck(:match)
    @tray.each { |transaction| transaction.mixed_payee_matches = mixed }
    @tray_total = current_budget.unsorted_transactions.count
    @refresh = current_budget.refresh
    @connections = current_budget.mercury_connections.to_a
  end

  private

  def month_param
    Date.strptime(params[:month].to_s, "%Y-%m")
  rescue Date::Error
    Date.current
  end
end
