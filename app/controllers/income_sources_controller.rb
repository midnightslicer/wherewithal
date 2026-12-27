# What comes in: a check and how often it comes (IncomeSource), from a
# month on or for one month alone (PlanMonth).
class IncomeSourcesController < ApplicationController
  include BudgetScoped
  include PlanMonth

  before_action :set_source, only: [ :edit, :update, :destroy ]

  def new
    @income_source = current_budget.income_sources.new(plan_month: @month, applies: applies_param, frequency: future_month? ? "monthly" : "biweekly")
  end

  def create
    @income_source = current_budget.income_sources.new({ plan_month: @month, applies: applies_param }.merge(source_params))
    if @income_source.save
      redirect_to back_to_plan, notice: "Added #{@income_source.name}: #{saved_text}#{applies_text(@income_source)}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @income_source.applies = applies_param
  end

  def update
    if @income_source.update(source_params.merge(applies: applies_param))
      redirect_to back_to_plan, notice: "Saved #{@income_source.name}: #{saved_text}#{applies_text(@income_source)}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @income_source.applies = applies_param || "on"
    @income_source.take_off!
    redirect_to back_to_plan, notice: "Took #{@income_source.name} off your income#{applies_text(@income_source)}.", status: :see_other
  end

  private

  def set_source
    @income_source = current_budget.income_sources.find_by(id: params[:id]) or return not_found
    @income_source.plan_month = @month
  end

  def source_params
    params.require(:income_source).permit(:name, :amount, :frequency, :plans_on)
  end

  # What the source now brings to the plan, for the notice.
  def saved_text
    if @income_source.counts_on_nothing?
      "nothing to count on, so what comes in adds to its month"
    elsif @income_source.follows_last_month?
      "#{helpers.money(@income_source.planned_cents_in(@month))} this month, from what came in last month"
    elsif @income_source.varies?
      "counting on #{helpers.money(@income_source.monthly_cents)} a month"
    else
      "about #{helpers.money(@income_source.monthly_cents)} a month"
    end
  end
end
