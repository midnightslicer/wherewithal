# Leaving the current budget, or taking someone else off it. The last
# person can't leave: a budget nobody's on would be lost to everyone (an
# admin can delete it instead).
class BudgetMembersController < ApplicationController
  include BudgetScoped

  def destroy
    membership = current_budget.budget_memberships.includes(:user).find_by(id: params[:id]) or return not_found
    if current_budget.budget_memberships.count <= 1
      return redirect_to(budget_path, alert: "You're the only one on #{current_budget.name}, so you can't leave it. Nothing changed.")
    end

    membership.destroy!
    if membership.user == current_user
      session.delete(:current_budget_id)
      redirect_to root_path, notice: "You left #{current_budget.name}.", status: :see_other
    else
      redirect_to budget_path, notice: "Took #{membership.user.display_name} off #{current_budget.name}.", status: :see_other
    end
  end
end
