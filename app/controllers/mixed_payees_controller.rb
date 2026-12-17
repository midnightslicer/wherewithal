# A payee whose purchases shouldn't teach an ordinary filing rule. Marking
# one removes a matching rule; forgetting it lets rules work normally again.
class MixedPayeesController < ApplicationController
  include BudgetScoped

  before_action :set_transaction, only: :create

  def create
    MixedPayee.mark!(@transaction, by: current_user)
    current_budget.broadcast_refresh
    redirect_back_or_to bank_transaction_path(@transaction),
      notice: "#{@transaction.payee} will wait to be sorted. It won't learn a rule.", status: :see_other
  end

  def destroy
    marker = current_budget.mixed_payees.find_by(id: params[:id]) or return not_found
    marker.forget!
    current_budget.broadcast_refresh
    redirect_to filing_rules_path, notice: "Forgot #{marker.match}. Later purchases can learn rules again.", status: :see_other
  end

  private

  def set_transaction
    @transaction = current_budget.bank_transactions.find_by(id: params[:id] || params[:transaction_id]) or not_found
  end
end
