# The Banks page: the budget's Mercury connections (one API token each),
# its other banks (PlaidConnectionsController) and the accounts they bring in,
# with the refresh clock. Adding or fixing
# a connection reads it straight away so a wrong token says so here.
class MercuryConnectionsController < ApplicationController
  include BudgetScoped

  rate_limit to: 10, within: 10.minutes, only: [ :create, :update ], with: -> {
    redirect_to bank_accounts_path, alert: "Too many tries. Wait a few minutes and try again. Nothing was added."
  }

  before_action :set_connection, only: [ :update, :destroy ]

  def index
    load_page
    @connection = current_budget.mercury_connections.new(name: suggested_name)
  end

  def create
    @connection = current_budget.mercury_connections.new(connection_params.merge(added_by: current_user))
    unless @connection.save
      load_page
      return render(:index, status: :unprocessable_content)
    end

    result = current_budget.refresh.connection!(@connection)
    if result.ok?
      accounts = @connection.bank_accounts.count
      redirect_to bank_accounts_path, notice: "Connected #{@connection.reload.label}: #{helpers.pluralize(accounts, 'account')} " \
                                              "and #{helpers.pluralize(result.new_count, 'transaction')}."
    else
      redirect_to bank_accounts_path, alert: result.errors.first
    end
  end

  # A new token for a connection that stopped working, or a new name.
  def update
    attrs = params.require(:mercury_connection).permit(:name, :api_token)
    if attrs[:api_token].present?
      @connection.replace_token!(attrs[:api_token])
      result = current_budget.refresh.connection!(@connection)
      if result.ok?
        redirect_to bank_accounts_path, notice: "#{@connection.label} is reading again."
      else
        redirect_to bank_accounts_path, alert: result.errors.first
      end
    elsif @connection.update(name: attrs[:name])
      redirect_to bank_accounts_path, notice: "Renamed it #{@connection.name}."
    else
      redirect_to bank_accounts_path, alert: "#{@connection.errors.full_messages.to_sentence}. Nothing changed."
    end
  end

  # Disconnecting drops its accounts and their transactions from the
  # budget (the money stays in Mercury, of course).
  def destroy
    @connection.destroy
    current_budget.broadcast_refresh
    redirect_to bank_accounts_path, notice: "Disconnected #{@connection.label}. Its accounts and transactions are gone from #{current_budget.name}.",
                                    status: :see_other
  end

  private

  def set_connection
    @connection = current_budget.mercury_connections.find_by(id: params[:id]) or not_found
  end

  def connection_params
    params.require(:mercury_connection).permit(:name, :api_token, :environment)
  end

  def load_page
    @connections = current_budget.mercury_connections.includes(:bank_accounts, :added_by).order(:created_at).to_a
    @plaid_connections = current_budget.plaid_connections.includes(:bank_accounts, :added_by).order(:created_at).to_a
    @refresh = current_budget.refresh
  end

  def suggested_name
    @connections.any? ? "Business" : "Personal"
  end
end
