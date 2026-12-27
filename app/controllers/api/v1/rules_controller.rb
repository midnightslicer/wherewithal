# Where the budget files things by itself (FilingRule): made by filing
# with `remember`, and forgotten here. Forgetting never unfiles anything.
module Api
  module V1
    class RulesController < BaseController
      before_action :require_change!, only: :destroy

      def index
        rules = current_budget.filing_rules.includes(:category, :income_source, :created_by).order(:match)
        mixed_payees = current_budget.mixed_payees.includes(:created_by).order(:match)
        render json: { rules: rules.map { rule_json(_1) },
                       mixed_payees: mixed_payees.map { mixed_payee_json(_1) } }
      end

      def destroy
        rule = find!(current_budget.filing_rules, params[:id], "rule")
        rule.destroy!
        render_done("Forgot the rule for #{rule.match}. What it already filed stays put.")
      end
    end
  end
end
