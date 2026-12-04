# First-run setup: one page that names the first budget and creates the first
# (admin) account, or restores a backup zip from another server (Backup)
# instead. Email/SMTP is optional and lives in Admin > Settings.
#
# A fresh server is open to whoever reaches it first, so outside development
# the page asks for the setup code printed in the server's log at boot (see
# AppSettings.setup_code). Opening /setup?code=... skips typing it.
class SetupController < ApplicationController
  include AccountSignup

  skip_before_action :require_setup
  before_action :require_no_users!
  before_action :require_unlocked, except: :unlock
  rate_limit to: 5, within: 5.minutes, only: :restore, with: -> {
    redirect_to setup_path, alert: "Too many restores. Wait a few minutes and try again."
  }
  rate_limit to: 10, within: 5.minutes, only: :unlock, with: -> {
    redirect_to setup_path, alert: "Too many attempts. Wait a few minutes and try again."
  }

  def show
    @user = User.new(color: User.suggested_color)
    @budget_name = ""
  end

  def unlock
    if AppSettings.valid_setup_code?(params[:code])
      session[:setup_unlocked] = true
      redirect_to setup_path
    else
      flash.now[:alert] = "That setup code doesn't match. Copy it from the server log (or run bin/rails setup:code)."
      render :unlock, status: :unprocessable_content
    end
  end

  def passkey_options
    render_signup_passkey_options(User.new(signup_params))
  end

  def create
    @budget_name = params[:budget_name].to_s.strip.presence || "Our budget"
    @user = User.new(signup_params.merge(admin: true))

    if attach_signup_passkey(@user) && create_first_account
      session.delete(:setup_unlocked)
      sign_in(:user, @user)
      redirect_to bank_accounts_path, notice: "You're all set. Next, connect your Mercury account."
    else
      render :show, status: :unprocessable_content
    end
  end

  # POST /setup/restore: a backup zip from Admin > Backup on another server.
  # Replaces this (empty) server's data; everyone then signs in as before.
  def restore
    file = params[:backup]
    unless file.respond_to?(:path)
      redirect_to setup_path, alert: "Choose a backup zip to restore."
      return
    end

    result = Backup.restore(file.path)
    session.delete(:setup_unlocked)
    # Emailed links should point here now, as on a fresh setup.
    Setting.set("app_url", request.base_url) unless ENV["APP_URL"].present?
    redirect_to new_user_session_path, notice: result.summary
  rescue Backup::Invalid => error
    redirect_to setup_path, alert: error.message
  end

  private

  def create_first_account
    created = false
    User.transaction do
      raise ActiveRecord::Rollback if User.exists? || !@user.save

      budget = Budget.create!(name: @budget_name, started_by: @user)
      @user.budget_memberships.create!(budget: budget)
      # Links in emails need the public address; this is the one the admin
      # is using right now. Editable in Admin > Settings; APP_URL overrides.
      Setting.set("app_url", request.base_url) if Setting.get("app_url").blank?
      created = true
    end
    created
  end

  def require_no_users!
    redirect_to root_path if User.exists?
  end

  def require_unlocked
    return if !AppSettings.setup_code_required? || session[:setup_unlocked]

    if params[:code].present? && AppSettings.valid_setup_code?(params[:code])
      session[:setup_unlocked] = true
      redirect_to setup_path if request.get?
    else
      render :unlock, status: (request.get? ? :ok : :forbidden), formats: :html
    end
  end
end
