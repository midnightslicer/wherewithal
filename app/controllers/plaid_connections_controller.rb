# Banks other than Mercury, connected through Plaid. `new` and `edit` are the
# page that opens Plaid Link (plaid_link_controller.js) with a token made for
# this person; what Link hands back is posted to `create` or `update`, which
# swap it for an access token on the server. The browser never sees that.
#
#   new / create   a new bank
#   edit / update  one that's here: signing in again or changing which
#                  accounts are shared (Plaid's update mode), or, when Plaid
#                  has forgotten it, connecting it again. Also renaming.
#   resume         where some banks send people back to (OAuth): Link carries
#                  on with the token it started with, kept in the session.
#
# These pages alone may run Plaid's script (AGENTS.md), so they are always
# loaded whole, never by Turbo: a policy belongs to the document.
class PlaidConnectionsController < ApplicationController
  include BudgetScoped

  LINK_PAGES = %i[new edit resume].freeze

  before_action :require_plaid!, only: [ *LINK_PAGES, :create ]
  before_action :set_connection, only: [ :edit, :update, :destroy ]

  rate_limit to: 20, within: 10.minutes, only: [ :new, :edit, :create, :update ], with: -> {
    redirect_to bank_accounts_path, alert: "Too many tries. Wait a few minutes and try again. Nothing changed."
  }

  content_security_policy only: LINK_PAGES do |policy|
    policy.script_src(*policy.script_src, "https://cdn.plaid.com/link/v2/stable/link-initialize.js")
    policy.frame_src :self, "https://cdn.plaid.com"
    policy.connect_src(*policy.connect_src, Plaid::Client::HOSTS.fetch(AppSettings.plaid_environment))
  end

  def new
    open_link(Plaid::Client.new)
  end

  def edit
    open_link(@connection.token? ? @connection.client : Plaid::Client.new, choose_accounts: !@connection.needs_sign_in?)
  end

  def resume
    started = session[:plaid_link]
    unless started && started["budget_id"] == current_budget.id && params[:oauth_state_id].present?
      return redirect_to(bank_accounts_path, alert: "That bank sign-in has run out, so nothing was connected. Start it again here.")
    end

    @connection = current_budget.plaid_connections.find_by(id: started["connection_id"]) or return not_found if started["connection_id"]
    @link_token = started["token"]
    @received_redirect_uri = request.original_url
    render :new
  end

  def create
    # Started for one budget, finished after switching to another in a second tab.
    if params[:budget_id].to_s != current_budget.id.to_s
      return redirect_to(bank_accounts_path, alert: "You switched budgets while connecting, so nothing was connected. Start again from the right one.")
    end

    item = Plaid::Client.new.exchange(params.require(:public_token))
    connection = keep(item) { current_budget.plaid_connections.create!(name: "New bank", added_by: current_user, **item) }
    import = read(connection)
    if import.ok?
      redirect_to bank_accounts_path, notice: connected_text(import)
    else
      redirect_to bank_accounts_path, alert: import.error
    end
  rescue Plaid::Client::Error => error
    redirect_to bank_accounts_path, alert: "#{error.message} Nothing was connected."
  rescue ActiveRecord::RecordInvalid
    # `keep` has already handed the new token back to Plaid.
    redirect_to bank_accounts_path, alert: "That bank is already connected here. Nothing was added."
  end

  def update
    if params[:plaid_connection]
      rename
    elsif @connection.token?
      finish_repair # Plaid keeps the same access token, so there's nothing to swap
    else
      relink
    end
  rescue Plaid::Client::Error => error
    redirect_to bank_accounts_path, alert: "#{error.message} Nothing changed."
  rescue ActiveRecord::RecordInvalid
    redirect_to bank_accounts_path, alert: "That bank is already connected here. Nothing changed."
  end

  # Drops its accounts and their transactions from the budget, as
  # disconnecting Mercury does, and Plaid is told to forget it.
  def destroy
    @connection.destroy
    current_budget.broadcast_refresh
    redirect_to bank_accounts_path, notice: "Disconnected #{@connection.label}. Its accounts and transactions are gone from #{current_budget.name}.",
                                    status: :see_other
  end

  private

  def require_plaid!
    return if AppSettings.plaid_configured?

    redirect_to bank_accounts_path, alert: "This server isn't set up for banks other than Mercury yet."
  end

  def set_connection
    @connection = current_budget.plaid_connections.find_by(id: params[:id]) or not_found
  end

  def open_link(client, **options)
    @link_token = client.link_token(user: current_user, redirect_uri: redirect_uri, **options)
    session[:plaid_link] = { "token" => @link_token, "budget_id" => current_budget.id, "connection_id" => @connection&.id }
    render :new
  rescue Plaid::Client::Error => error
    redirect_to bank_accounts_path, alert: "#{error.message} Nothing changed."
  end

  # Where a bank may send people back to. It has to be on Plaid's list, so
  # it's only given at the server's public address, on https (or localhost,
  # in Plaid's sandbox). Without it banks still open in a window of their own.
  def redirect_uri
    return unless request.base_url == AppSettings.app_url.to_s.chomp("/")

    plaid_return_url if request.ssl? || (request.host == "localhost" && AppSettings.plaid_environment == "sandbox")
  end

  # What Plaid gave us, or, if we can't keep it, handed back: it would be
  # charged for every month with nothing here to say so.
  def keep(item)
    item.slice!("access_token", "item_id")
    item.symbolize_keys!
    yield
  rescue StandardError
    PlaidForgetJob.forget(item[:access_token]) if item[:access_token]
    raise
  end

  def read(connection)
    session.delete(:plaid_link)
    import = current_budget.refresh.connection!(connection).imports.first
    PlaidCatchUpJob.follow(import)
    import
  end

  def rename
    if @connection.update(params.require(:plaid_connection).permit(:name))
      redirect_to bank_accounts_path, notice: "Renamed it #{@connection.name}."
    else
      redirect_to bank_accounts_path, alert: "#{@connection.errors.full_messages.to_sentence}. Nothing changed."
    end
  end

  def finish_repair
    import = read(@connection)
    if import.ok?
      redirect_to bank_accounts_path, notice: "#{@connection.label} is reading again."
    else
      redirect_to bank_accounts_path, alert: import.error
    end
  end

  def relink
    item = Plaid::Client.new.exchange(params.require(:public_token))
    different = false
    keep(item) do
      bank = Plaid::Client.new(item[:access_token]).item["institution_id"]
      different = @connection.institution_id.present? && bank.present? && bank != @connection.institution_id
      @connection.relink!(**item) unless different
    end
    if different
      PlaidForgetJob.forget(item[:access_token])
      return redirect_to(bank_accounts_path, alert: "That was a different bank, so #{@connection.label} hasn't changed. To add it too, connect it as a new one.")
    end

    finish_repair
  end

  def connected_text(import)
    connection = import.connection.reload
    text = "Connected #{connection.label}: #{helpers.pluralize(connection.bank_accounts.count, 'account')} " \
           "and #{helpers.pluralize(import.new_count, 'transaction')}."
    text += " More are on their way and will show up over the next few minutes." unless import.complete?
    if import.already_here.any?
      labels = import.already_here.map(&:label).to_sentence
      text += " #{labels} #{import.already_here.one? ? 'was' : 'were'} already here, so this second copy isn't counted."
    end
    text
  end
end
