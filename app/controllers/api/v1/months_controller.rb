# One month of the budget, as the Month page shows it (MonthPlan): income
# planned and received, every category's planned, spent and left, what's
# left to plan, and the tray. And setting that month's income by hand
# (MonthIncome), as the Month page's "Change" does.
module Api
  module V1
    class MonthsController < BaseController
      before_action :require_change!, only: [ :set_income, :clear_income ]
      before_action :set_month

      def show
        render json: month_json(current_budget.plan(@month))
      end

      # PUT /months/2026-12/income {amount}
      def set_income
        income = current_budget.month_incomes.find_or_initialize_by(month: @month)
        income.amount = money_param(:amount) || raise(Refused, "Send amount (or amount_cents): what #{@month.strftime('%B')} plans on.")
        income.save!
        plan = current_budget.plan(@month)
        render_done("#{@month.strftime('%B %Y')} now plans on #{money(income.amount_cents)}.", month: month_json(plan))
      end

      # DELETE /months/2026-12/income: back to the usual figure.
      def clear_income
        current_budget.month_incomes.where(month: @month).delete_all
        plan = current_budget.plan(@month)
        render_done("#{@month.strftime('%B %Y')} is back to the usual #{money(plan.income_planned_cents)}.", month: month_json(plan))
      end

      private

      def set_month
        @month = month_param(params[:month])
        return if action_name == "show" || (Date.current << 24..Date.current >> 24).cover?(@month)

        raise Refused, "A month's income can be set up to two years either way of today."
      end

      def month_json(plan)
        {
          month: plan.month.strftime("%Y-%m"),
          label: plan.label,
          current: plan.current?,
          income: {
            planned_cents: plan.income_planned_cents,
            usual_cents: plan.income_usual_cents,
            set_by_hand: plan.set_by_hand.present?,
            received_cents: plan.income_received_cents,
            other_cents: plan.other_income_cents,
            extra_cents: plan.extra_cents,
            varies: plan.varies?
          },
          planned_cents: plan.planned_cents,
          left_to_plan_cents: plan.left_to_plan_cents,
          spent_cents: plan.spent_cents,
          spent_in_removed_categories_cents: plan.spent_elsewhere_cents,
          trimmed_for_lean_month_cents: plan.trimmed_cents,
          unsorted_count: plan.unsorted_count,
          income_sources: current_budget.income_sources.map { |source|
            { id: source.id, name: source.name, this_month_cents: plan.income_from(source),
              received_cents: plan.income_received_from(source) }
          },
          categories: plan.lines.map { |line| line_json(line, plan.month) }
        }
      end

      def line_json(line, month)
        category = line.category
        {
          id: category.id,
          name: category.name,
          must_pay: category.essential?,
          plan_type: category.plan_type,
          plan: plan_text(category),
          planned_cents: line.planned_cents,
          carried_in_cents: (line.carried_cents if category.carries?),
          available_cents: line.available_cents,
          spent_cents: line.spent_cents,
          left_cents: line.left_cents,
          over: line.over?,
          wanted_cents: (line.wanted_cents if line.trimmed?),
          due_month: (line.due_on&.strftime("%Y-%m") if category.bill?),
          due_this_month: (category.due_in?(month) if category.bill?)
        }.compact
      end
    end
  end
end
