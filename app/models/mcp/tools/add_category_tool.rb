module Mcp
  module Tools
    # Add a category to the plan: a set amount a month, a percent of
    # income, or a bill every few months.
    class AddCategoryTool < MCP::Tool
      tool_name "add_category"
      title "Add a category"
      description "Add a category to the plan (name, plus amount/amount_cents for a set amount, " \
                  "percent for a share of income, or plan_type \"bill\" with amount for the whole bill " \
                  "and every_months (2-12) and due_month (\"2026-12\" or a month name). must_pay for " \
                  "must-pays, carry_over for what's left carrying over, round_up for percents. " \
                  "month/applies say when it starts: month \"2026-12\" (default this month), " \
                  "applies \"on\" (from that month on, default) or \"only\" (that month alone)."
      input_schema(
        properties: {
          name: { type: "string" },
          amount_cents: { type: "integer" },
          amount: { type: [ "string", "number" ] },
          percent: { type: [ "string", "number" ] },
          plan_type: { type: "string", enum: %w[amount percent bill] },
          must_pay: { type: "boolean" },
          every_months: { type: "integer" },
          due_month: { type: "string", description: "For bills: \"2026-12\" or a month name." },
          carry_over: { type: "boolean" },
          round_up: { type: "boolean" },
          month: { type: "string", description: "\"2026-12\" (default: this month)." },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[name]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)

      class << self
        def call(name:, amount_cents: nil, amount: nil, percent: nil, plan_type: nil, must_pay: nil,
                 every_months: nil, due_month: nil, carry_over: nil, round_up: nil, month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            category = ctx.budget.category_to_add(name, ctx.month_arg(month))
            ctx.plan_month_for(category, month: month ? ctx.month_arg(month) : nil, applies: applies)
            category.start_over(category.plan_month) if category.persisted?
            args = { name: name, amount_cents: amount_cents, amount: amount, percent: percent, plan_type: plan_type,
                     must_pay: must_pay, every_months: every_months, due_month: due_month, carry_over: carry_over,
                     round_up: round_up }.compact
            ctx.assign_category(category, args)
            category.save!
            ctx.tell_others("added #{category.name} to the plan")
            ctx.ok("Added #{category.name}: #{ctx.plan_text(category)}#{', must pay' if category.essential?}#{ctx.applies_text(category)}.",
                   category: ctx.category_json(category))
          end
        end
      end
    end
  end
end
