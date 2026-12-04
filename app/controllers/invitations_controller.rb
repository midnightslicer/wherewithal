# Public invitation flow. The link's token is the only credential:
#   - new people create an account (passkey or password) and join;
#   - someone already signed in just confirms and joins the budget;
# An invitation without a budget starts a new one, named by whoever joins.
#   - someone with an account who isn't signed in is sent to sign in first
#     and brought back here afterwards.
class InvitationsController < ApplicationController
  include AccountSignup

  before_action :set_invitation
  rate_limit to: 10, within: 1.minute, only: [ :join, :passkey_options, :accept ], with: -> {
    redirect_to invitation_path(params[:token]), alert: "Too many attempts. Wait a minute and try again."
  }

  # GET /invitations/:token
  def show
    if current_user
      render :accept
    elsif @invitation.existing_user
      store_location_for(:user, invitation_path(params[:token]))
      render :sign_in_first
    else
      @user = User.new(email: @invitation.email, color: User.suggested_color(@invitation.budget))
    end
  end

  # POST /invitations/:token/passkey_options
  def passkey_options
    render_signup_passkey_options(build_user)
  end

  # POST /invitations/:token/join (new account)
  def join
    return redirect_to(invitation_path(params[:token])) if current_user

    @user = build_user
    if attach_signup_passkey(@user) && create_member
      sign_in(:user, @user)
      session[:current_budget_id] = @budget.id
      redirect_to(@invitation.own_budget? ? bank_accounts_path : root_path,
                  notice: @invitation.own_budget? ? "Welcome! Connect your Mercury account to get started." : "Welcome to #{@budget.name}!")
    else
      render :show, status: :unprocessable_content
    end
  end

  # POST /invitations/:token/accept (already signed in)
  def accept
    return redirect_to(invitation_path(params[:token])) unless current_user

    unless @invitation.open_link? || @invitation.email == current_user.email
      return redirect_to(invitation_path(params[:token]),
                         alert: "This invitation was sent to #{@invitation.email}. Sign out and join with that address.")
    end

    joined = false
    Invitation.transaction do
      raise ActiveRecord::Rollback unless @invitation.accept!

      @budget = invited_budget
      raise ActiveRecord::Rollback unless @budget.save

      BudgetMembership.find_or_create_by!(user: current_user, budget: @budget)
      current_user.invited_by_admin! if @invitation.from_admin?
      joined = true
    end
    unless joined
      return redirect_to(invitation_path(params[:token]), alert: "Give your budget a name. You haven't joined anything yet.")
    end

    session[:current_budget_id] = @budget.id
    redirect_to root_path, notice: @invitation.own_budget? ? "Started #{@budget.name}." : "You've joined #{@budget.name}."
  end

  private

  def set_invitation
    @invitation = Invitation.includes(:budget, :invited_by).find_by_raw_token(params[:token])
    render :invalid, status: :not_found, formats: :html unless @invitation&.pending?
  end

  # The invitation's budget, or a new one of their own, named on the form.
  def invited_budget
    @invitation.budget || Budget.new(name: params[:budget_name].to_s.strip, started_by: current_user || @user)
  end

  def build_user
    user = User.new(signup_params)
    user.email = @invitation.email if @invitation.email.present?
    user
  end

  def create_member
    created = false
    User.transaction do
      # Claim the invitation first: the conditional update makes it single use
      # even if the form is submitted twice at once.
      raise ActiveRecord::Rollback unless @invitation.accept!
      raise ActiveRecord::Rollback unless @user.save

      @budget = invited_budget
      unless @budget.save
        @user.errors.add(:base, "Give your budget a name.")
        raise ActiveRecord::Rollback
      end
      BudgetMembership.create!(user: @user, budget: @budget)
      @user.invited_by_admin! if @invitation.from_admin?
      created = true
    end
    @user.errors.add(:base, "This invitation has already been used.") unless created || @user.errors.any?
    created
  end
end
