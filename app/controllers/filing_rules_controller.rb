# What the budget has learned to file by itself ("Kroger: Groceries"), and
# forgetting one. Forgetting never unfiles anything already filed.
class FilingRulesController < ApplicationController
  include BudgetScoped

  def index
    @rules = current_budget.filing_rules.includes(:category, :income_source, :created_by).order(:match).to_a
    @mixed_payees = current_budget.mixed_payees.includes(:created_by).order(:match).to_a
  end

  def destroy
    rule = current_budget.filing_rules.find_by(id: params[:id]) or return not_found
    rule.destroy
    redirect_to filing_rules_path, notice: "Forgot the rule for #{rule.match}. What it already filed stays put.", status: :see_other
  end
end
