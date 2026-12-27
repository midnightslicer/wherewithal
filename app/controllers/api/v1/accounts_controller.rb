# The budget's bank accounts (and Cash), with the banks' balances from the
# last refresh. Only whether one counts toward the budget and its nickname
# change, as on the Banks page; connecting banks stays on the pages.
module Api
  module V1
    class AccountsController < BaseController
      before_action :require_change!, only: :update

      def index
        accounts = current_budget.bank_accounts.includes(:mercury_connection, :plaid_connection).in_display_order
        render json: { accounts: accounts.map { account_json(_1) } }
      end

      # {included, nickname}
      def update
        account = find!(current_budget.bank_accounts, params[:id], "account")
        account.included = boolean_param(:included) if params.key?(:included)
        account.nickname = params[:nickname].to_s.strip.presence if params.key?(:nickname)
        account.save!
        current_budget.broadcast_refresh
        message =
          if account.saved_change_to_included?
            account.included? ? "#{account.label} counts toward the budget again." : "#{account.label} no longer counts toward the budget."
          else
            "Saved #{account.label}."
          end
        render_done(message, account: account_json(account))
      end
    end
  end
end
