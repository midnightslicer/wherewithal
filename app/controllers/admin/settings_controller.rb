module Admin
  class SettingsController < BaseController
    KEYS = %w[app_name app_url smtp_host smtp_port smtp_user smtp_from plaid_client_id plaid_env].freeze
    # Never sent back to the browser: a blank field keeps what's saved, and
    # its checkbox clears it.
    SECRETS = %w[smtp_password plaid_secret].freeze

    def show
      @settings = KEYS.index_with { |key| Setting.get(key) }
      @saved = SECRETS.index_with { |key| Setting.get(key).present? }
      @smtp_tls = Setting.get("smtp_tls") == "true"
      @push_key = PushKeys.public_key
      @push_devices = PushSubscription.count
      @push_failing = PushSubscription.where.not(failed_at: nil).order(failed_at: :desc).first
    end

    def update
      values = params.fetch(:settings, {})
      KEYS.each { |key| Setting.set(key, values[key].to_s.strip.presence) }
      Setting.set("smtp_tls", values[:smtp_tls] == "1" ? "true" : nil)
      SECRETS.each do |key|
        if values["clear_#{key}"] == "1"
          Setting.set(key, nil)
        elsif values[key].present?
          Setting.set(key, values[key])
        end
      end
      redirect_to admin_settings_path, notice: "Settings saved."
    end

    # Sends synchronously so a wrong host or password shows up right here.
    def test_email
      SetupMailer.test_email(current_user.email).deliver_now
      redirect_to admin_settings_path, notice: "Test email sent to #{current_user.email}."
    rescue StandardError => error
      redirect_to admin_settings_path, alert: "The test email failed: #{error.message.truncate(200)}"
    end
  end
end
