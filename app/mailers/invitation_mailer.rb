class InvitationMailer < ApplicationMailer
  def invite(invitation, join_url)
    @invitation = invitation
    @join_url = join_url
    @budget = invitation.budget
    @inviter = invitation.invited_by
    @note = invitation.note

    # No budget: they'll start one of their own when they join.
    mail(to: invitation.email, subject: @budget ? "Join #{@budget.name} on #{@app_name}" : "You're invited to #{@app_name}")
  end
end
