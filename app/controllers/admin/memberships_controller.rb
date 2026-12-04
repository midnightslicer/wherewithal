module Admin
  # Taking someone off a budget (their account stays).
  class MembershipsController < BaseController
    def destroy
      membership = BudgetMembership.find_by!(budget_id: params[:budget_id], id: params[:id])
      membership.destroy
      redirect_to edit_admin_budget_path(params[:budget_id]),
                  notice: "#{membership.user.full_name} was taken off #{membership.budget.name}.", status: :see_other
    end
  end
end
