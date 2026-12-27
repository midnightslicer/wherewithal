# Adding, changing, reordering and removing the budget's categories.
# Each is for a month on, or for one month alone (PlanMonth).
class CategoriesController < ApplicationController
  include BudgetScoped
  include PlanMonth

  before_action :set_category, only: [ :edit, :update, :destroy ]

  def new
    @category = current_budget.categories.new(plan_month: @month, applies: applies_param, essential: params[:essential] == "1",
                                              plan_type: if params[:percent] == "1" then "percent"
                                                         elsif params[:bill] == "1" then "bill"
                                                         else "amount"
                                                         end)
  end

  def create
    @category = current_budget.category_to_add(category_params[:name], @month)
    @category.assign_attributes(category_params.merge(applies: applies_param))
    if @category.save
      tell_others("added #{@category.name} to the plan")
      redirect_to back_path || back_to_plan(anchor: helpers.dom_id(@category)), notice: "Added #{@category.name}: #{plan_text(@category)}#{applies_text(@category)}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @category.applies = applies_param
  end

  def update
    if @category.update(category_params.merge(applies: applies_param))
      tell_others("changed #{@category.name} in the plan")
      redirect_to activity_path || back_to_plan(anchor: helpers.dom_id(@category)), notice: "Saved #{@category.name}: #{plan_text(@category)}#{applies_text(@category)}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @category.applies = applies_param || "on"
    @category.take_off!
    tell_others("took #{@category.name} off the plan")
    redirect_to back_to_plan, notice: "Took #{@category.name} off the plan#{applies_text(@category)}.", status: :see_other
  end

  # PATCH /categories/order (ids[]): the Plan page's drag to reorder.
  def order
    ids = Array(params[:ids]).map(&:to_i)
    categories = current_budget.categories.where(id: ids).index_by(&:id)
    Category.transaction do
      ids.each_with_index { |id, index| categories[id]&.update_columns(position: index + 1) }
    end
    current_budget.broadcast_refresh # update_columns skips RefreshesBudget
    head :no_content
  end

  private

  def set_category
    @category = current_budget.categories.find_by(id: params[:id]) or return not_found
    @category.plan_month = @month
  end

  # The Month page's plus sends back=2026-11, to return there after adding.
  def back_path
    root_path(month: params[:back]) if params[:back].to_s.match?(/\A\d{4}-\d{2}\z/)
  end
  helper_method :back_path

  # A category's own Activity page sends activity=2026-11, to return there
  # after changing it.
  def activity_path
    bank_transactions_path(category: @category.id, month: params[:activity]) if params[:activity].to_s.match?(/\A\d{4}-\d{2}\z/)
  end
  helper_method :activity_path

  def category_params
    params.require(:category).permit(:name, :essential, :plan_type, :amount, :percent, :every_months, :due_month, :set_aside, :carry_over, :round_up)
  end

  def plan_text(category) = helpers.plan_text(category)

  def tell_others(what)
    current_budget.notify_members(except: current_user, category: "budget_changes",
                                  title: "#{current_user.display_name} #{what}", path: "/plan", tag: "plan-#{current_budget.id}")
  end
end
