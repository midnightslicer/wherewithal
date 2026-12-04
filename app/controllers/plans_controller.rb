# The plan, top to bottom in the order it's best filled in: what comes in,
# then the must-pays (the bills that aren't up for debate), then the
# percentages (savings, giving), then everything else around what's left.
class PlansController < ApplicationController
  include BudgetScoped

  def show
    @plan = current_budget.plan
    @income_sources = current_budget.income_sources.to_a
  end
end
