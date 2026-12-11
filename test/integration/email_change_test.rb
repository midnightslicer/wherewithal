require "test_helper"

# Changing email comes from Hearth Auth (its own tests cover the details);
# these check it's wired into Wherewithal's account page and settings.
class EmailChangeTest < ActionDispatch::IntegrationTest
  setup do
    @member = users(:member)
    sign_in @member
  end

  test "without SMTP, the email changes straight away, with the password" do
    get account_root_path
    assert_select "#email form[action='#{account_email_path}'] input[name='email_change[email]']"

    patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "wrong" } }
    assert_response :unprocessable_content
    assert_select "#email .flash-alert", text: /Current password is incorrect/
    assert_equal "member@example.com", @member.reload.email

    patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "password" } }
    assert_redirected_to account_root_path
    assert_equal "new@example.com", @member.reload.email

    sign_out @member
    post user_session_path, params: { user: { email: "new@example.com", password: "password" } }
    assert_redirected_to root_path
  end

  test "an email someone else has is refused" do
    patch account_email_path, params: { email_change: { email: users(:admin).email, current_password: "password" } }
    assert_response :unprocessable_content
    assert_equal "member@example.com", @member.reload.email
  end

  test "with SMTP, the new address confirms it, and the old one hears about it" do
    Setting.set("smtp_host", "smtp.example.com")
    patch account_email_path, params: { email_change: { email: "new@example.com", current_password: "password" } }
    assert_redirected_to account_root_path
    assert_equal "member@example.com", @member.reload.email

    perform_enqueued_jobs
    mail = ActionMailer::Base.deliveries.last
    assert_equal [ "new@example.com" ], mail.to
    token = Rack::Utils.parse_query(URI(mail.text_part.body.to_s[%r{http://\S+/users/email_change\?token=\S+}]).query)["token"]

    assert_enqueued_emails 1 do
      post user_email_change_path, params: { token: token }
    end
    assert_equal "new@example.com", @member.reload.email
  ensure
    Setting.set("smtp_host", nil)
  end

  test "sign-up says the email can be changed later" do
    sign_out @member
    invitation = Invitation.create!(budget: budgets(:smiths), invited_by: users(:admin), email: "kid@example.com")
    get invitation_path(invitation.raw_token)
    assert_select "small", text: /change it on your account page/
  end
end
