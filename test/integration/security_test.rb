require "test_helper"

# Regression tests for the security review: each one pins a hole that was
# open before.
class SecurityTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:admin)
    @member = users(:member)
    @budget = budgets(:smiths)
  end

  test "bank text is escaped in flash messages and in the tray" do
    sign_in @member
    transaction = bank_transactions(:kroger)
    transaction.update!(counterparty_name: "<img src=x onerror=alert(1)>")
    get root_path
    assert_no_match(/<img src=x/, response.body)
    post transaction_filing_path(transaction), params: { to: "transfer" }
    follow_redirect!
    assert_response :success
    assert_no_match(/<img src=x/, response.body)
    assert_match(/&lt;img src=x/, response.body)
  end

  test "the saved SMTP password is never sent back to the browser" do
    Setting.set("smtp_password", "hunter2-secret")
    sign_in @admin
    get admin_settings_path
    assert_response :success
    assert_no_match(/hunter2-secret/, response.body)

    patch admin_settings_path, params: { settings: { smtp_host: "smtp.example.com", smtp_password: "" } }
    assert_equal "hunter2-secret", Setting.get("smtp_password"), "blank keeps the saved password"
    patch admin_settings_path, params: { settings: { clear_smtp_password: "1" } }
    assert_nil Setting.get("smtp_password")
  end

  test "SMTP TLS checkbox round-trips" do
    sign_in @admin
    patch admin_settings_path, params: { settings: { smtp_tls: "1" } }
    assert_equal "true", Setting.get("smtp_tls")
    patch admin_settings_path, params: { settings: { smtp_tls: "0" } }
    assert_nil Setting.get("smtp_tls")
  end

  test "invite links use the saved public address, not the Host header" do
    Setting.set("app_url", "https://status.example.org")
    sign_in @admin
    post admin_invitations_path, params: { invitation: { email: "", budget_id: @budget.id } },
                                 headers: { "Host" => "evil.example" }
    # The redirect honors the Host header, but the link inside the page must not.
    get URI(response.location).path
    assert_select "input#invite_link[value^=?]", "https://status.example.org/invitations/"
  end

  test "revoking an invitation works" do
    invitation = Invitation.create!(email: "x@example.com", budget: @budget, invited_by: @admin)
    sign_in @admin
    delete admin_invitation_path(invitation)
    assert_redirected_to admin_invitations_path
    assert_not Invitation.exists?(invitation.id)
  end

  test "switching budget needs a signed-in member" do
    post switch_budget_path, params: { budget_id: @budget.id }
    assert_redirected_to new_user_session_path
  end

  test "members can't reach the admin area" do
    sign_in @member
    [ admin_users_path, admin_settings_path, admin_budgets_path, admin_invitations_path ].each do |path|
      get path
      assert_response :not_found, path # not even that it exists
    end
  end

  test "a member without a budget sees who to ask, not a redirect loop" do
    @member.budget_memberships.destroy_all
    sign_in @member
    get root_path
    assert_redirected_to no_budget_path
    follow_redirect!
    assert_response :success
    assert_select "h2", "You're not on a budget"
    assert_select "p", /Admin User/
  end

  test "pages carry a content security policy" do
    sign_in @member
    get root_path
    policy = response.headers["Content-Security-Policy"]
    assert_match(/script-src 'self'/, policy)
    assert_match(/object-src 'none'/, policy)
  end

  test "receipt detail is filtered out of request logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    logged = filter.filter({ slices: [ { category_id: 1, amount_cents: -100, note: "private receipt note",
                                        items: [ { name: "Private oat milk", amount_cents: 59 } ] } ] })
    assert_no_match "private receipt note", logged.inspect
    assert_no_match "Private oat milk", logged.inspect
  end

  test "there is no public sign-up route" do
    get "/users/sign_up"
    assert_response :not_found
  end

  test "photos need a signed-in person, and direct uploads are closed" do
    sign_in @member
    patch account_profile_path, params: { user: { avatar: fixture_file_upload("avatar.png", "image/png") } }
    path = Rails.application.routes.url_helpers.rails_blob_path(@member.reload.avatar, only_path: true)
    get path
    assert_response :redirect
    post rails_direct_uploads_path, params: { blob: { filename: "x.png", byte_size: 1, checksum: "x", content_type: "image/png" } }
    assert_response :forbidden

    sign_out @member
    get path
    assert_response :unauthorized
  end

  test "an admin's security reset signs the person out everywhere" do
    sign_in @member
    get root_path
    assert_response :success

    @member.reset_sign_in_security!
    get root_path
    assert_redirected_to new_user_session_path
  end

  test "a new password forgets every remembered device" do
    @member.remember_me!
    assert @member.remember_token

    @member.update!(password: "a-new-password")
    assert_nil @member.reload.remember_token
    assert_nil @member.remember_created_at
  end

  test "payees, amounts and searches are filtered out of request logs" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    logged = filter.filter("q" => "Private", "search" => "Private", "month" => "2026-12", "category_id" => 7,
                           "cash_entry" => { "payee" => "Private", "amount" => "43.21" }, "amount_cents" => 4321,
                           "category" => { "set_aside" => "43.21", "percent" => "43.21" }, "bank_account" => { "nickname" => "Private" })
    assert_no_match(/Private|43\.?21/, logged.inspect)
    assert_equal [ "2026-12", 7 ], logged.values_at("month", "category_id")
  end

  test "what a push or an email says stays out of the job log" do
    log = StringIO.new
    was, ActiveJob::Base.logger = ActiveJob::Base.logger, ActiveSupport::Logger.new(log)
    SendPushJob.perform_later(1, "Kroger: $84.12")
    NotificationMailer.update(users(:member), category: "new_transactions", title: "Kroger: $84.12", body: nil, path: "/", budget: budgets(:smiths)).deliver_later
    assert_match "Enqueued SendPushJob", log.string
    assert_match "Enqueued ActionMailer::MailDeliveryJob", log.string
    assert_no_match(/Kroger|84\.12/, log.string)
  ensure
    ActiveJob::Base.logger = was
  end
end
