module Mcp
  module Tools
    # Set one month's income by hand (in place of the usual figure), or
    # clear it back to the usual figure.
    class SetMonthIncomeTool < MCP::Tool
      tool_name "set_month_income"
      title "Set a month's income"
      description "Set one month's income by hand, in place of the usual figure from the income sources " \
                  "(month \"2026-12\" or \"current\", default this month; amount or amount_cents). " \
                  "Send clear: true instead to go back to the usual figure."
      input_schema(
        properties: {
          month: { type: "string", description: "\"current\" (default) or \"2026-12\"." },
          amount_cents: { type: "integer" },
          amount: { type: [ "string", "number" ] },
          clear: { type: "boolean", description: "Back to the usual figure." }
        },
        required: []
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(month: nil, amount_cents: nil, amount: nil, clear: false, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            month = ctx.month_arg(month)
            raise Mcp::Refused, "A month can be changed up to two years either way of today." unless (Date.current << 24..Date.current >> 24).cover?(month)

            if clear
              ctx.budget.month_incomes.where(month: month).delete_all
              ctx.budget.broadcast_refresh
              plan = ctx.budget.plan(month)
              next ctx.ok("#{month.strftime('%B %Y')} is back to the usual #{ctx.money(plan.income_planned_cents)}.", **ctx.month_json(plan))
            end

            cents = ctx.cents_for({ amount_cents: amount_cents, amount: amount })
            raise Mcp::Refused, "Send amount (or amount_cents): what #{month.strftime('%B')} plans on." if cents.nil?

            income = ctx.budget.month_incomes.find_or_initialize_by(month: month)
            income.amount = Money.format_plain(cents)
            income.save!
            ctx.budget.broadcast_refresh
            ctx.ok("#{month.strftime('%B %Y')} now plans on #{ctx.money(income.amount_cents)}.",
                   **ctx.month_json(ctx.budget.plan(month)))
          end
        end
      end
    end
  end
end
