module Mcp
  module Tools
    # File one transaction, as dragging it out of the tray does: under a
    # category, as income, as a transfer, or back to unsorted. `remember`
    # files the rest of the tray from the same payee, and later ones too.
    class FileTransactionTool < MCP::Tool
      tool_name "file_transaction"
      title "File a transaction"
      description "File one transaction (by id, from list_unsorted or get_budget). file_as: " \
                  "\"category\" with category_id, \"income\" with income_from (an income source id or \"other\"), " \
                  "\"transfer\", or \"unsorted\" to put it back in the tray. " \
                  "remember: true also files the rest of the tray from this payee and makes a rule for later ones " \
                  "(not for mixed payees, which sell everything: split those instead)."
      input_schema(
        properties: {
          transaction_id: { type: "integer", description: "The transaction's id." },
          file_as: { type: "string", enum: %w[category income transfer unsorted], description: "How to file it." },
          category_id: { type: "integer", description: "Required when file_as is category." },
          income_from: { type: [ "integer", "string" ], description: "When file_as is income: an income source id, or \"other\"." },
          remember: { type: "boolean", description: "File the rest of the tray from this payee and remember it." }
        },
        required: %w[transaction_id file_as]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(transaction_id:, file_as:, category_id: nil, income_from: nil, remember: false, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            transaction = ctx.find!(ctx.budget.bank_transactions.includes(:bank_account, slices: :category), transaction_id, "transaction")
            if file_as.to_s == "unsorted"
              transaction.unfile!
              ctx.budget.broadcast_refresh
              next ctx.ok("#{transaction.payee} is back in the tray.", transaction: ctx.transaction_json(transaction))
            end

            as, category, from = ctx.filing_target(file_as, category_id, income_from)
            also, remembered, mixed = ctx.file_one(transaction, as, category, from, remember: !!remember)
            ctx.after_filing
            message = "Filed #{transaction.payee} (#{ctx.money(transaction.amount_cents)}) under #{transaction.filing_label}."
            message += " #{also} other#{'s' unless also == 1} from them went there too." if also.positive?
            message += " Later ones will go there too." if remembered && also.zero?
            if remember && !remembered && mixed
              message += " No rule was made: #{transaction.payee} sells everything, so it won't be filed automatically. Split its transactions instead."
            end
            ctx.ok(message, transaction: ctx.transaction_json(transaction), also_filed: also)
          end
        end
      end
    end
  end
end
