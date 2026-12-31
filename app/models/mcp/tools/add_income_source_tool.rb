module Mcp
  module Tools
    # Add income that comes in regularly: one check and how often, or
    # income that varies.
    class AddIncomeSourceTool < MCP::Tool
      tool_name "add_income_source"
      title "Add an income source"
      description "Add income: name, amount (or amount_cents) and frequency " \
                  "(weekly, biweekly, monthly, yearly, or \"varies\"). For \"varies\", plans_on is \"amount\" " \
                  "(count on this amount a month) or \"last_month\" (plan on what came in the month before); " \
                  "an amount of 0 counts on nothing, so what comes in adds to its month. " \
                  "month/applies say when it starts, as with categories."
      input_schema(
        properties: {
          name: { type: "string" },
          amount_cents: { type: "integer" },
          amount: { type: [ "string", "number" ] },
          frequency: { type: "string" },
          plans_on: { type: "string", enum: %w[amount last_month] },
          month: { type: "string" },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[name]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)

      class << self
        def call(name:, amount_cents: nil, amount: nil, frequency: nil, plans_on: nil, month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            source = ctx.budget.income_sources.new
            ctx.plan_month_for(source, month: month ? ctx.month_arg(month) : nil, applies: applies)
            args = { name: name, amount_cents: amount_cents, amount: amount, frequency: frequency, plans_on: plans_on }.compact
            ctx.assign_income_source(source, args)
            source.save!
            ctx.tell_others("added #{source.name} to the income")
            ctx.ok("Added #{source.name}: #{ctx.saved_text(source)}#{ctx.applies_text(source)}.", income_source: ctx.income_source_json(source))
          end
        end
      end
    end
  end
end
