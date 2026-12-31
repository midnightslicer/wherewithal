module Mcp
  module Tools
    # The budget at a glance: who the key acts as, what's in the plan and
    # the accounts, how many transactions wait in the tray.
    class GetBudgetTool < MCP::Tool
      tool_name "get_budget"
      title "Get budget"
      description "Overview of the budget: its name, the key's person and whether it can change things, " \
                  "the categories and income in this month's plan (with ids), the bank accounts, " \
                  "how many transactions are unsorted, and when the banks were last read. " \
                  "Call this first to find the ids filing and planning tools need."
      input_schema(properties: {}, required: [])
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            budget = ctx.budget
            refresh = budget.refresh
            timeline = budget.timeline
            ctx.ok(
              "#{budget.name}. #{budget.unsorted_transactions.count} transaction(s) waiting in the tray.",
              budget: { id: budget.id, name: budget.name, time_zone: (budget.zone || Time.zone).tzinfo.name,
                        today: Date.current.iso8601, this_month: Date.current.strftime("%Y-%m") },
              key: { name: ctx.api_key.name, can_change: ctx.api_key.can_change?, acts_as: ctx.user.display_name },
              people: budget.members_by_name.map(&:display_name),
              unsorted_count: budget.unsorted_transactions.count,
              bank_refresh: { last_refreshed_at: budget.synced_at&.iso8601, running: refresh.running?,
                              next_automatic_at: refresh.next_automatic_at&.iso8601, early_refresh_available: refresh.early_available? },
              categories: timeline.categories(Date.current.beginning_of_month).map { ctx.category_json(_1) },
              income_sources: timeline.income_sources(Date.current.beginning_of_month).map { |source| ctx.income_source_json(source) },
              accounts: budget.bank_accounts.includes(:mercury_connection, :plaid_connection).in_display_order.map { ctx.account_json(_1) }
            )
          end
        end
      end
    end
  end
end
