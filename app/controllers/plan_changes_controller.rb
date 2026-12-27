# Undoing changes to the plan: one of them, or everything a month has of
# its own (its income set by hand too), which puts it back to the plan.
class PlanChangesController < ApplicationController
  include BudgetScoped
  include PlanMonth

  def destroy
    change = current_budget.plan_changes.find_by(id: params[:id])
    return not_found unless change&.undoable?

    name = change.item.name
    change.undo!
    redirect_to back_to_plan, notice: "Undid the change to #{name}.", status: :see_other
  end

  # DELETE /plan/changes?month=2027-04
  def clear
    current_budget.plan_changes.own(@month).to_a.each(&:undo!)
    current_budget.month_incomes.where(month: @month).delete_all
    current_budget.broadcast_refresh
    redirect_to back_to_plan, notice: "#{helpers.month_name(@month)} is back to the plan.", status: :see_other
  end
end
