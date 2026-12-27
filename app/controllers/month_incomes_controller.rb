# One month's income, set by hand in place of the usual figure (MonthIncome):
# "December plans on $6,200". Taking it away puts the month back to usual.
class MonthIncomesController < ApplicationController
  include BudgetScoped
  include PlanMonth

  def edit
    @plan = current_budget.plan(@month)
    @month_income = @plan.set_by_hand || current_budget.month_incomes.new(month: @month)
    @history = current_budget.income_history(before: @month)
  end

  def update
    @month_income = current_budget.month_incomes.find_or_initialize_by(month: @month)
    @month_income.amount = params.require(:month_income)[:amount].to_s
    if @month_income.save
      redirect_to month_page_path(@month),
                  notice: "#{@month.strftime('%B')} now plans on #{helpers.money(@month_income.amount_cents)}."
    else
      @plan = current_budget.plan(@month)
      @history = current_budget.income_history(before: @month)
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    current_budget.month_incomes.where(month: @month).delete_all
    plan = current_budget.plan(@month)
    redirect_to month_page_path(@month), status: :see_other,
                notice: "#{@month.strftime('%B')} is back to the usual #{helpers.money(plan.income_planned_cents)}."
  end
end
