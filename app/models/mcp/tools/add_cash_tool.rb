module Mcp
  module Tools
    # Cash spent or received, typed in by hand: the cash account's entry.
    class AddCashTool < MCP::Tool
      tool_name "add_cash"
      title "Add cash"
      description "Add a cash purchase or payment (money not on a bank card): payee, amount (amount_cents " \
                  "or amount like \"12.50\"), direction \"out\" (spent, default) or \"in\" (received), and " \
                  "optionally a date (YYYY-MM-DD, defaults to today) and a note. File it at once with " \
                  "file_as (\"category\" with category_id, \"income\" with income_from, or \"transfer\"), " \
                  "or leave it in the tray to sort later."
      input_schema(
        properties: {
          payee: { type: "string", description: "What it was for, e.g. \"Farmers market\"." },
          amount_cents: { type: "integer", description: "The amount in cents (positive)." },
          amount: { type: [ "string", "number" ], description: "The amount in dollars, e.g. \"12.50\"." },
          direction: { type: "string", enum: %w[out in], description: "\"out\" spent (default) or \"in\" received." },
          date: { type: "string", description: "YYYY-MM-DD. Defaults to today." },
          note: { type: "string" },
          file_as: { type: "string", enum: %w[category income transfer], description: "File it at once, instead of the tray." },
          category_id: { type: "integer", description: "Required when file_as is category." },
          income_from: { type: [ "integer", "string" ], description: "When file_as is income: an income source id, or \"other\"." }
        },
        required: %w[payee]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)

      class << self
        def call(payee:, amount_cents: nil, amount: nil, direction: "out", date: nil, note: nil,
                 file_as: nil, category_id: nil, income_from: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            cents = ctx.cents_for({ amount_cents: amount_cents, amount: amount })
            raise Mcp::Refused, "Send amount (or amount_cents): how much cash." if cents.nil?
            raise Mcp::Refused, "direction must be out (spent) or in (received)." unless %w[out in].include?(direction.to_s)

            attributes = { payee: payee.to_s, amount: Money.format_plain(cents), direction: direction.to_s, to: "" }
            attributes[:note] = note.to_s if note
            attributes[:occurred_on] = ctx.date_arg(date) if date
            if file_as
              as, category, from = ctx.filing_target(file_as, category_id, income_from)
              target = category&.id || (from == :other ? "other" : from&.id)
              attributes[:to] = [ as, target ].compact.join("-")
            end
            entry = CashEntry.new(budget: ctx.budget, **attributes)
            unless entry.save(by: ctx.user, via: "agent", agent: ctx.agent_name)
              raise Mcp::Refused, "Nothing was saved: #{entry.errors.full_messages.to_sentence}."
            end

            transaction = entry.transaction
            ctx.after_filing
            label = transaction.filing_label
            ctx.ok("Added #{transaction.payee}: #{ctx.money(transaction.amount_cents.abs)} cash#{label ? ", under #{label}" : ', in the tray to sort'}.",
                   transaction: ctx.transaction_json(transaction))
          end
        end
      end
    end
  end
end
