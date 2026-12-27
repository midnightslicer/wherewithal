# DELETE /plan_changes/7: undoes one change to the plan. Their ids are in a
# month's `changes`.
module Api
  module V1
    class PlanChangesController < BaseController
      before_action :require_change!

      def destroy
        change = find!(current_budget.plan_changes, params[:id], "plan change")
        raise Refused, "That month is over, so what it was planned at stays." unless change.undoable?

        name = change.item.name
        change.undo!
        tell_others("undid a change to #{name} in the plan")
        render_done("Undid the change to #{name}.")
      end
    end
  end
end
