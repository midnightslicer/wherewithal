module Mcp
  module Tools
    # Change an income source (only what's sent changes).
    class UpdateIncomeSourceTool < MCP::Tool
      tool_name "update_income_source"
      title "Update an income source"
      description "Change an income source: send income_source_id and only the fields to change " \
                  "(name, amount/amount_cents, frequency, plans_on). month/applies say when, as with categories."
      input_schema(
        properties: {
          income_source_id: { type: "integer" },
          name: { type: "string" },
          amount_cents: { type: "integer" },
          amount: { type: [ "string", "number" ] },
          frequency: { type: "string" },
          plans_on: { type: "string", enum: %w[amount last_month] },
          month: { type: "string" },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[income_source_id]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(income_source_id:, name: nil, amount_cents: nil, amount: nil, frequency: nil, plans_on: nil,
                 month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            source = ctx.find!(ctx.budget.income_sources, income_source_id, "income source")
            ctx.plan_month_for(source, month: month ? ctx.month_arg(month) : nil, applies: applies)
            args = { name: name, amount_cents: amount_cents, amount: amount, frequency: frequency, plans_on: plans_on }.compact
            ctx.assign_income_source(source, args)
            source.save!
            ctx.tell_others("changed #{source.name} in the income")
            ctx.ok("Saved #{source.name}: #{ctx.saved_text(source)}#{ctx.applies_text(source)}.", income_source: ctx.income_source_json(source))
          end
        end
      end
    end
  end
end
