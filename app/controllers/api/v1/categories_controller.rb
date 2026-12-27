# The plan's categories, as the Plan page has them. A category is planned
# as a set amount a month, a percent of income, or a bill every few months
# (saved for a share at a time); must-pays come first. A change is from a
# month on, or for that month alone.
module Api
  module V1
    class CategoriesController < BaseController
      before_action :require_change!, except: [ :index, :show ]
      before_action :set_category, only: [ :show, :update, :destroy ]

      def index
        render json: { categories: current_budget.categories_in(month_param).map { category_json(_1) } }
      end

      def show
        render json: category_json(@category)
      end

      def create
        category = set_plan_month(current_budget.category_to_add(params[:name], month_param))
        category.start_over(category.plan_month) if category.persisted?
        assign(category)
        category.save!
        tell_others("added #{category.name} to the plan")
        render_done("Added #{category.name}: #{plan_text(category)}#{', must pay' if category.essential?}#{applies_text(category)}.",
                    status: :created, category: category_json(category))
      end

      # Only what's sent changes.
      def update
        assign(@category)
        @category.save!
        tell_others("changed #{@category.name} in the plan")
        render_done("Saved #{@category.name}: #{plan_text(@category)}#{', must pay' if @category.essential?}#{applies_text(@category)}.", category: category_json(@category))
      end

      def destroy
        @category.take_off!
        tell_others("took #{@category.name} off the plan")
        render_done("Took #{@category.name} off the plan#{applies_text(@category)}.")
      end

      # PUT /categories/order {ids: [3, 1, 2]}: the Plan page's order.
      def order
        ids = Array(params.require(:ids)).map(&:to_i)
        categories = current_budget.categories.where(id: ids).index_by(&:id)
        missing = ids - categories.keys
        raise Refused.new("No category #{missing.first} in this budget.", status: :not_found) if missing.any?

        Category.transaction do
          ids.each_with_index { |id, index| categories[id].update_columns(position: index + 1) }
        end
        current_budget.broadcast_refresh # update_columns skips RefreshesBudget
        render_done("Put the categories in order.", categories: current_budget.categories_in.map { category_json(_1) })
      end

      private

      def set_category
        @category = set_plan_month(find!(current_budget.categories, params[:id], "category"))
      end

      # name, must_pay, plan_type, amount (a month; the whole bill for a
      # bill), percent, every_months, due_month, set_aside, carry_over,
      # round_up.
      def assign(category)
        category.name = params[:name].to_s if params.key?(:name)
        category.essential = boolean_param(:must_pay) if params.key?(:must_pay)
        if params.key?(:plan_type)
          raise Refused, "plan_type must be one of #{Category::PLAN_TYPES.join(', ')}." unless Category::PLAN_TYPES.include?(params[:plan_type])

          category.plan_type = params[:plan_type]
        end
        amount = money_param(:amount)
        category.amount = amount if amount
        category.percent = params[:percent].to_s if params.key?(:percent)
        category.every_months = params[:every_months].to_i if params.key?(:every_months)
        category.due_month = params[:due_month].to_s if params.key?(:due_month)
        set_aside = money_param(:set_aside)
        # Only when it starts as a bill; after that what's set aside is worked out.
        category.set_aside = set_aside if set_aside && category.plan_type_was != "bill"
        category.carry_over = boolean_param(:carry_over) if params.key?(:carry_over)
        category.round_up = boolean_param(:round_up) if params.key?(:round_up)
        if (category.new_record? || !category.on_plan?) && amount.nil? && !category.percent?
          raise Refused, "Send amount (or amount_cents): #{category.bill? ? 'the whole bill' : 'what it gets a month'}."
        end
        if category.percent? && category.percent_bps.zero? && !params.key?(:percent)
          raise Refused, "Send percent: the share of income it gets, like 10."
        end
      end
    end
  end
end
