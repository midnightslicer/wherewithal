# Invitation links: Hearth Auth handles joining as someone new, accepting
# while signed in, and signing in first (HearthAuth::InvitationsController).
# Here: which budget they join. An invitation without a budget starts a new
# one, named by whoever joins (an admin inviting a new family).
class InvitationsController < HearthAuth::InvitationsController
  private

  def find_invitation(raw_token)
    Invitation.includes(:budget, :invited_by).find_by_raw_token(raw_token)
  end

  def new_signup_user(attributes = {})
    User.new({ color: User.suggested_color(@invitation.budget) }.merge(attributes))
  end

  def join_group(user)
    @budget = @invitation.budget || Budget.new(name: params[:budget_name].to_s.strip, started_by: user)
    unless @budget.save
      user.errors.add(:base, "Give your budget a name.")
      return false
    end
    BudgetMembership.find_or_create_by!(user: user, budget: @budget)
    user.invited_by_admin! if @invitation.from_admin?
  end

  def after_join(_user)
    session[:current_budget_id] = @budget.id
  end

  def after_join_path(_user)
    @invitation.own_budget? && action_name == "join" ? bank_accounts_path : root_path
  end

  def join_notice(_user)
    @invitation.own_budget? ? "Welcome! Connect your Mercury account to get started." : "Welcome to #{@budget.name}!"
  end

  def accept_notice(_user)
    @invitation.own_budget? ? "Started #{@budget.name}." : "You've joined #{@budget.name}."
  end
end
