# Activity: every transaction in a month, newest first, filterable by
# account, by how it was filed and by category or income (a category's or
# income's box on the Month page opens its list), each refilable from its
# own page.
class BankTransactionsController < ApplicationController
  include BudgetScoped

  PER_PAGE = 100

  def index
    @month = month_param
    scope = current_budget.bank_transactions.where(bank_account_id: current_budget.bank_accounts.select(:id))
                          .in_month(@month).includes(:filed_by, :income_source, slices: :category).newest_first
    @accounts = current_budget.bank_accounts.in_display_order.to_a
    if (account = @accounts.find { _1.id.to_s == params[:account].to_s })
      @account = account
      scope = scope.where(bank_account: account)
    end
    if params[:category].present?
      @category = current_budget.categories.find_by(id: params[:category]) or return not_found
      scope = scope.with_category(@category.id)
      @line = current_budget.plan(@month).lines.find { _1.category == @category }
    elsif params[:income].present?
      @income = params[:income] == "other" ? :other : current_budget.income_sources.find_by(id: params[:income])
      return not_found unless @income

      scope = scope.income_from(@income)
      @plan = current_budget.plan(@month)
      @income = @plan.timeline.income_source(@income.id, @month) unless @income == :other
    end
    @filter = params[:show].presence_in(%w[unsorted rule agent]) || "all"
    scope = case @filter
    when "unsorted" then scope.unsorted
    when "rule", "agent" then scope.where(filed_via: @filter)
    else scope
    end
    if params[:q].present?
      @query = params[:q].to_s.strip
      scope = scope.search(@query)
    end
    rows = scope.limit(PER_PAGE + 1).to_a
    @more = rows.size > PER_PAGE
    @transactions = rows.first(PER_PAGE)
    accounts = @accounts.index_by(&:id) # all of the budget's, read above for the menu
    @transactions.each { |transaction| transaction.association(:bank_account).target = accounts[transaction.bank_account_id] }
  end

  def show
    @transaction = current_budget.bank_transactions.includes(:bank_account, :filed_by, slices: :category).find_by(id: params[:id]) or return not_found
    @rule = current_budget.filing_rules.find_by(match: @transaction.match_key)
    @mixed_payee = @transaction.mixed_payee
    @return_to = bank_transaction_path(@transaction)
    @paybacks = @transaction.paybacks.includes(:payment_transaction).to_a
                .sort_by { |payback| [ payback.paid? ? 1 : 0, payback.name.to_s.downcase ] }
    @payback = Payback.new
    @payment_candidates = Payback.chargeable?(@transaction) ? payment_candidates : []
  end

  private

  def payment_candidates
    current_budget.bank_transactions.counted.unsorted.where(amount_cents: 1..)
              .where(occurred_on: (@transaction.occurred_on - 7.days)..(Date.current + 1.day))
              .where.not(id: @transaction.id)
              .where.not(id: current_budget.paybacks.where.not(payment_transaction_id: nil).pluck(:payment_transaction_id))
              .newest_first.limit(50).to_a
  end

  def month_param
    # Four digits: planning up to the year 200000 would tie the server up.
    Date.strptime(params[:month].to_s[/\A\d{4}-\d{1,2}\z/].to_s, "%Y-%m")
  rescue Date::Error
    Date.current.beginning_of_month
  end
end
