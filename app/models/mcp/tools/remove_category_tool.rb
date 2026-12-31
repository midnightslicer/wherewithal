module Mcp
  module Tools
    # Take a category off the plan, from a month on or for one month.
    class RemoveCategoryTool < MCP::Tool
      tool_name "remove_category"
      title "Remove a category"
      description "Take a category off the plan. month/applies say when: month \"2026-12\" " \
                  "(default this month), applies \"on\" (from that month on, default) or \"only\" (that month alone). " \
                  "What's filed under it stays filed."
      input_schema(
        properties: {
          category_id: { type: "integer" },
          month: { type: "string" },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[category_id]
      )
      annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(category_id:, month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            category = ctx.find!(ctx.budget.categories, category_id, "category")
            ctx.plan_month_for(category, month: month ? ctx.month_arg(month) : nil, applies: applies)
            category.take_off!
            ctx.tell_others("took #{category.name} off the plan")
            ctx.ok("Took #{category.name} off the plan#{ctx.applies_text(category)}.", category: ctx.category_json(category))
          end
        end
      end
    end
  end
end
