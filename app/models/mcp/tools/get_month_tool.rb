module Mcp
  module Tools
    # One month of the budget, as the Month page shows it: income planned
    # and received, every category's planned, spent and left, what's left
    # to plan, and how many transactions wait in the tray.
    class GetMonthTool < MCP::Tool
      tool_name "get_month"
      title "Get a month"
      description "Show a month's plan and spending: income planned and received, and for each " \
                  "category what was planned, spent, and left (over flags a category over its plan), " \
                  "plus what's left to plan and how many transactions are unsorted. " \
                  "Use month \"current\" (the default) for this month, or a month like \"2026-11\"."
      input_schema(
        properties: {
          month: { type: "string", description: "\"current\" (default) or a month like \"2026-11\"." }
        },
        required: []
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(month: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            plan = ctx.budget.plan(ctx.month_arg(month))
            ctx.ok("#{plan.label}: #{ctx.money(plan.income_planned_cents)} planned on, " \
                   "#{ctx.money(plan.spent_cents)} spent, #{plan.unsorted_count} in the tray.", **ctx.month_json(plan))
          end
        end
      end
    end
  end
end
