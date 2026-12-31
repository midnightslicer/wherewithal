module Mcp
  module Tools
    # Change a category's plan (only what's sent changes), from a month
    # on or for one month alone.
    class UpdateCategoryTool < MCP::Tool
      tool_name "update_category"
      title "Update a category"
      description "Change a category's plan: send category_id and only the fields to change " \
                  "(name, amount/amount_cents, percent, plan_type, must_pay, every_months, due_month, " \
                  "carry_over, round_up). month/applies say when: month \"2026-12\" (default this month), " \
                  "applies \"on\" (from that month on, default) or \"only\" (that month alone)."
      input_schema(
        properties: {
          category_id: { type: "integer" },
          name: { type: "string" },
          amount_cents: { type: "integer" },
          amount: { type: [ "string", "number" ] },
          percent: { type: [ "string", "number" ] },
          plan_type: { type: "string", enum: %w[amount percent bill] },
          must_pay: { type: "boolean" },
          every_months: { type: "integer" },
          due_month: { type: "string" },
          carry_over: { type: "boolean" },
          round_up: { type: "boolean" },
          month: { type: "string" },
          applies: { type: "string", enum: %w[on only] }
        },
        required: %w[category_id]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(category_id:, name: nil, amount_cents: nil, amount: nil, percent: nil, plan_type: nil, must_pay: nil,
                 every_months: nil, due_month: nil, carry_over: nil, round_up: nil, month: nil, applies: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            category = ctx.find!(ctx.budget.categories, category_id, "category")
            ctx.plan_month_for(category, month: month ? ctx.month_arg(month) : nil, applies: applies)
            args = { name: name, amount_cents: amount_cents, amount: amount, percent: percent, plan_type: plan_type,
                     must_pay: must_pay, every_months: every_months, due_month: due_month, carry_over: carry_over,
                     round_up: round_up }.compact
            ctx.assign_category(category, args)
            category.save!
            ctx.tell_others("changed #{category.name} in the plan")
            ctx.ok("Saved #{category.name}: #{ctx.plan_text(category)}#{', must pay' if category.essential?}#{ctx.applies_text(category)}.",
                   category: ctx.category_json(category))
          end
        end
      end
    end
  end
end
