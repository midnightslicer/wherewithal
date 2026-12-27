# The plan, top to bottom in the order it's best filled in: what comes in,
# then the must-pays (the bills that aren't up for debate), then the
# percentages (savings, giving), then everything else around what's left.
# ?month=2027-04 is the plan as April has it.
class PlansController < ApplicationController
  include BudgetScoped
  include PlanMonth

  def show
    @plan = current_budget.plan(@month)
  end
end
