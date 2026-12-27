# GET /api/v1: where an agent starts. The budget, who the key acts as and
# what it may do, and everything it needs to file and plan (categories,
# income, accounts), so most conversations need one more call at most.
module Api
  module V1
    class BudgetsController < BaseController
      skip_before_action :authenticate!, only: :missing

      def show
        budget = current_budget
        refresh = budget.refresh
        timeline = budget.timeline
        render json: {
          budget: { id: budget.id, name: budget.name, time_zone: (budget.zone || Time.zone).tzinfo.name,
                    today: Date.current.iso8601, this_month: Date.current.strftime("%Y-%m") },
          key: { name: api_key.name, can_change: api_key.can_change?, acts_as: current_user.display_name },
          skill: { version: AgentSkill.version, url: "#{AgentSkill.api_url(request.base_url)}/skill" },
          people: budget.members_by_name.map(&:display_name),
          unsorted_count: budget.unsorted_transactions.count,
          bank_refresh: { last_refreshed_at: budget.synced_at&.iso8601, running: refresh.running?,
                          next_automatic_at: refresh.next_automatic_at&.iso8601, early_refresh_available: refresh.early_available? },
          categories: timeline.categories(Date.current.beginning_of_month).map { category_json(_1) },
          income_sources: income_sources_json(timeline),
          accounts: budget.bank_accounts.includes(:mercury_connection, :plaid_connection).in_display_order.map { account_json(_1) }
        }
      end

      # Anything under /api/v1 that isn't a route.
      def missing
        render_error("There's no #{request.method} #{request.path}. The skill's reference lists every route.", :not_found)
      end
    end
  end
end
