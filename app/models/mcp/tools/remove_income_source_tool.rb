module Mcp
  module Tools
    # Take an income source off the income, from a month on or for one month.
    class RemoveIncomeSourceTool < MCP::Tool
      tool_name "remove_income_source"
      title "Remove an income source"
      description "Take an income source off the income. month/applies say when: month \"2026-12\" " \
                  "(default this month), applies \"on\" (from that month on, default) or \"only\" (that month alone)."
      input_schema(
        properties: {
          income_source_id: { type: "integer" },
          month: { type: "string" },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[income_source_id]
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(income_source_id:, month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            source = ctx.find!(ctx.budget.income_sources, income_source_id, "income source")
            ctx.plan_month_for(source, month: month ? ctx.month_arg(month) : nil, applies: applies)
            source.take_off!
            ctx.tell_others("took #{source.name} off the income")
            ctx.ok("Took #{source.name} off the income#{ctx.applies_text(source)}.", income_source: ctx.income_source_json(source))
          end
        end
      end
    end
  end
end
