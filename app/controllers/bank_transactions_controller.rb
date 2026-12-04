# Activity: every transaction in a month, newest first, filterable by
# account, by how it was filed and by category (a category's card on the
# Month page opens its list), each refilable from its own page.
class BankTransactionsController < ApplicationController
  include BudgetScoped

  PER_PAGE = 100

  def index
    @month = month_param
    scope = current_budget.bank_transactions.where(bank_account_id: current_budget.bank_accounts.select(:id))
                          .in_month(@month).includes(:bank_account, :category, :filed_by).newest_first
    @accounts = current_budget.bank_accounts.in_display_order.to_a
    if (account = @accounts.find { _1.id.to_s == params[:account].to_s })
      @account = account
      scope = scope.where(bank_account: account)
    end
    if params[:category].present?
      @category = current_budget.all_categories.find_by(id: params[:category]) or return not_found
      scope = scope.where(filed_as: "category", category: @category)
      @line = current_budget.plan(@month).lines.find { _1.category == @category }
    end
    @filter = params[:show].presence_in(%w[unsorted rule assistant]) || "all"
    scope = case @filter
    when "unsorted" then scope.unsorted
    when "rule", "assistant" then scope.where(filed_via: @filter)
    else scope
    end
    @transactions = scope.limit(PER_PAGE).to_a
    @more = scope.offset(PER_PAGE).exists?
  end

  def show
    @transaction = current_budget.bank_transactions.includes(:bank_account, :category, :filed_by).find_by(id: params[:id]) or return not_found
    @categories = current_budget.categories.to_a
    @rule = current_budget.filing_rules.find_by(match: @transaction.match_key)
  end

  private

  def month_param
    Date.strptime(params[:month].to_s, "%Y-%m")
  rescue Date::Error
    Date.current.beginning_of_month
  end
end
