# What comes in: a check and how often it comes (IncomeSource).
class IncomeSourcesController < ApplicationController
  include BudgetScoped

  before_action :set_source, only: [ :edit, :update, :destroy ]

  def new
    @income_source = current_budget.income_sources.new(frequency: "biweekly")
  end

  def create
    @income_source = current_budget.income_sources.new(source_params)
    if @income_source.save
      redirect_to plan_path, notice: "Added #{@income_source.name}: #{saved_text}."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @income_source.update(source_params)
      redirect_to plan_path, notice: "Saved #{@income_source.name}: #{saved_text}."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @income_source.destroy
    redirect_to plan_path, notice: "Took #{@income_source.name} off your income.", status: :see_other
  end

  private

  def set_source
    @income_source = current_budget.income_sources.find_by(id: params[:id]) or not_found
  end

  def source_params
    params.require(:income_source).permit(:name, :amount, :frequency, :plans_on)
  end

  # What the source now brings to the plan, for the notice.
  def saved_text
    if @income_source.counts_on_nothing?
      "nothing to count on, so what comes in adds to its month"
    elsif @income_source.follows_last_month?
      "#{helpers.money(@income_source.planned_cents_in(Date.current))} this month, from what came in last month"
    elsif @income_source.varies?
      "counting on #{helpers.money(@income_source.monthly_cents)} a month"
    else
      "about #{helpers.money(@income_source.monthly_cents)} a month"
    end
  end
end
