# Payees whose transactions need splitting: remember the payee, so a rule
# can't file the whole amount under one category by mistake. The mark is on
# the budget-wide payee match, not on one transaction.
module Api
  module V1
    class MixedPayeesController < BaseController
      before_action :require_change!

      def create
        transaction = find!(current_budget.bank_transactions, params[:transaction_id], "transaction")
        mixed = MixedPayee.mark!(transaction, by: current_user, agent: agent_name)
        current_budget.broadcast_refresh
        render_done("Marked #{mixed.match} as mixed. Rules won't file this payee automatically; split its transactions.",
                    status: :created, mixed_payee: mixed_payee_json(mixed))
      end

      def destroy
        mixed = find!(current_budget.mixed_payees, params[:id], "mixed payee")
        mixed.forget!
        current_budget.broadcast_refresh
        render_done("Forgot that #{mixed.match} is mixed. Rules may file this payee again.")
      end
    end
  end
end
