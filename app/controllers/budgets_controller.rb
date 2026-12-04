# The current budget's own page (name, clock, who's on it, inviting
# someone onto it), starting another budget (admins, and up to
# User::BUDGET_ALLOWANCE for those an admin invited: see User), and
# switching between the ones you're on.
# Everyone on a budget can do the rest: sharing a budget means managing it
# together.
class BudgetsController < ApplicationController
  before_action :authenticate_user!
  before_action :require_budget!, only: [ :show, :update ]
  before_action -> { not_found unless current_user.may_start_budgets? }, only: [ :new, :create ]
  before_action :refuse_when_used_up, only: [ :new, :create ]

  # Not on any budget (left the last one, or was taken off it), and not an
  # admin who could start one: who to ask.
  def none
    redirect_to root_path if current_budget
  end

  def show
    load_page
  end

  def update
    @budget = current_budget
    if @budget.update(params.require(:budget).permit(:name, :time_zone))
      redirect_to budget_path, notice: "Saved #{@budget.name}."
    else
      load_page
      render :show, status: :unprocessable_content
    end
  end

  def new
    @budget = Budget.new
  end

  # Another budget of your own (a business, say). You're its only member
  # until you invite someone onto it.
  def create
    @budget = Budget.new(params.require(:budget).permit(:name).merge(time_zone: current_budget&.time_zone, started_by: current_user))
    if @budget.save
      @budget.budget_memberships.create!(user: current_user)
      session[:current_budget_id] = @budget.id
      redirect_to bank_accounts_path, notice: "Started #{@budget.name}. Connect a Mercury account to fill it in."
    else
      render :new, status: :unprocessable_content
    end
  end

  # POST /switch_budget: only to one you're on.
  def switch
    budget = current_user.budgets.find_by(id: params[:budget_id])
    if budget
      session[:current_budget_id] = budget.id
      redirect_to root_path, notice: "Switched to #{budget.name}."
    else
      redirect_back(fallback_location: root_path, alert: "You aren't on that budget, so nothing changed.")
    end
  end

  private

  def refuse_when_used_up
    return if current_user.can_start_budgets?

    redirect_back fallback_location: (current_budget ? root_path : no_budget_path),
                  alert: "You've started #{User::BUDGET_ALLOWANCE} budgets, the most one person can. Ask an admin if you need another."
  end

  def load_page
    @budget ||= current_budget
    @members = current_budget.budget_memberships.includes(user: { avatar_attachment: :blob }).sort_by { _1.user.full_name.downcase }
    @invitations = current_budget.invitations.includes(:invited_by).where(accepted_at: nil).where("expires_at > ?", Time.current).order(:created_at)
    @rules_count = current_budget.filing_rules.count
  end
end
