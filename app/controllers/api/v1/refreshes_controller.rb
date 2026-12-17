# POST /refresh: the Refresh button. Mercury is read every two hours, and
# each round allows one early refresh (BankRefresh); it runs in the
# background, so the answer says it started, not what came in.
module Api
  module V1
    class RefreshesController < BaseController
      before_action :require_change!

      def create
        refresh = current_budget.refresh
        if refresh.running?
          render_done("Already refreshing. Check back in a minute.", status: :accepted, running: true)
        elsif current_budget.mercury_connections.none?
          raise Refused, "No Mercury account is connected yet. Someone on the budget connects one on the Banks page."
        elsif !refresh.early_available?
          render json: { error: "This round's early refresh is used. The next one is automatic.",
                         next_automatic_at: refresh.next_automatic_at&.iso8601 }, status: :too_many_requests
        else
          BankRefreshJob.perform_later(current_budget.id, early: true)
          render_done("Refreshing from Mercury. New transactions land in the tray in a minute or so.", status: :accepted, running: true)
        end
      end
    end
  end
end
