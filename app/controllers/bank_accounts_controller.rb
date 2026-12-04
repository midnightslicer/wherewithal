# One account's settings: whether it counts toward the budget (a business
# account you only want to watch, say) and what to call it.
class BankAccountsController < ApplicationController
  include BudgetScoped

  def update
    account = current_budget.bank_accounts.find_by(id: params[:id]) or return not_found
    account.update!(params.require(:bank_account).permit(:included, :nickname))
    current_budget.broadcast_refresh
    message =
      if account.saved_change_to_included?
        account.included? ? "#{account.label} counts toward the budget again." : "#{account.label} no longer counts toward the budget."
      else
        "Saved #{account.label}."
      end
    redirect_to bank_accounts_path, notice: message, status: :see_other
  end
end
