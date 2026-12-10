# Sign-in, first-run setup and invitations come from the hearth_auth gem.
# Settings live in the database (Admin > Settings), so most of these are
# lambdas, read each time.
HearthAuth.configure do |config|
  config.app_name = -> { AppSettings.app_name }
  config.email_enabled = -> { AppSettings.smtp_configured? }
  config.url_options = -> { AppSettings.url_options }
  config.account_parent_controller = "Account::BaseController"
  config.account_template = "account/profiles/show"
  # The setup and invitation forms: name, color (HearthAuth's email and
  # password come with them).
  config.signup_fields = [ :first_name, :last_name, :color, :custom_color ]
end
