# Inviting someone onto the current budget (a spouse, say): they get the
# same accounts, plan and tray. Anyone on the budget can invite. The
# invitation always names this budget; the form can't choose another.
class BudgetInvitationsController < ApplicationController
  include BudgetScoped

  rate_limit to: 20, within: 1.hour, only: :create, with: -> {
    redirect_to budget_path, alert: "That's a lot of invitations. Wait a while and try again."
  }

  before_action :refuse_when_full, only: [ :new, :create ]

  def new
    @invitation = current_budget.invitations.new
  end

  # The join link holds the raw token, which is only known right now, so
  # it's handed to #show once through the flash for copying.
  def create
    @invitation = current_budget.invitations.new(params.require(:invitation).permit(:email, :note).merge(invited_by: current_user))
    if @invitation.save
      join_url = invitation_url(@invitation.raw_token, **AppSettings.url_options)
      emailed = @invitation.email.present? && AppSettings.smtp_configured?
      InvitationMailer.invite(@invitation, join_url).deliver_later if emailed
      flash[:invite_link] = join_url
      flash[:notice] = emailed ? "Invitation emailed to #{@invitation.email}." : "Invitation made. Copy the link and send it however you like."
      redirect_to budget_invitation_path(@invitation)
    else
      render :new, status: :unprocessable_content
    end
  end

  def show
    @invitation = current_budget.invitations.find_by(id: params[:id]) or return not_found
    @join_url = flash[:invite_link]
  end

  def destroy
    invitation = current_budget.invitations.find_by(id: params[:id]) or return not_found
    invitation.destroy
    redirect_to budget_path, notice: "Took back the invitation#{" for #{invitation.email}" if invitation.email}.", status: :see_other
  end

  private

  def refuse_when_full
    return unless current_budget.full?

    redirect_to budget_path, alert: "#{current_budget.name} is full: a budget can have #{Budget::MAX_PEOPLE} people, counting open invitations. " \
                                    "Take back an invitation or take someone off to make room. Nobody was invited."
  end
end
