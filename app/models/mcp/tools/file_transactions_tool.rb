module Mcp
  module Tools
    # File many transactions at once (sorting a whole tray): all or
    # nothing, checked whole first.
    class FileTransactionsTool < MCP::Tool
      tool_name "file_transactions"
      title "File many transactions"
      description "File several transactions at once, all or nothing. Each item: transaction_id, " \
                  "file_as (\"category\" with category_id, \"income\" with income_from, \"transfer\", or " \
                  "\"unsorted\"), and remember (optional). At most 200 at once."
      input_schema(
        properties: {
          filings: {
            type: "array", description: "The filings, each an object as described.",
            items: {
              type: "object",
              properties: {
                transaction_id: { type: "integer" },
                file_as: { type: "string", enum: %w[category income transfer unsorted] },
                category_id: { type: "integer" },
                income_from: { type: [ "integer", "string" ] },
                remember: { type: "boolean" }
              },
              required: %w[transaction_id file_as]
            }
          }
        },
        required: %w[filings]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      MAX_BATCH = 200

      class << self
        def call(filings:, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            raise Mcp::Refused, "filings must be a list." unless filings.is_a?(Array)
            raise Mcp::Refused, "At most #{MAX_BATCH} filings at once." if filings.size > MAX_BATCH

            planned = []
            filed = also = ignored = 0
            BankTransaction.transaction do
              transactions = ctx.budget.bank_transactions.includes(:bank_account, :income_source, :filed_by, :entered_by, slices: :category)
                                .where(id: filings.filter_map { |item| item[:transaction_id] || item["transaction_id"] }).index_by(&:id)
              transactions.each_value { |transaction| transaction.just_read = true }
              planned = filings.each_with_index.map do |item, index|
                begin
                  transaction = transactions[item[:transaction_id].to_s.to_i] or
                    raise Mcp::Refused, "No transaction #{item[:transaction_id]} in this budget."
                  if item[:file_as].to_s == "unsorted"
                    [ transaction, "unsorted", nil, nil, false ]
                  else
                    as, category, from = ctx.filing_target(item[:file_as], item[:category_id], item[:income_from])
                    [ transaction, as, category, from, !!item[:remember] ]
                  end
                rescue Mcp::Refused => error
                  raise Mcp::Refused, "Nothing was filed. Filing #{index + 1} (transaction #{item[:transaction_id].inspect}): #{error.message}"
                end
              end
              planned.each do |transaction, as, category, from, remember|
                if as == "unsorted"
                  transaction.unfile!
                else
                  count, _made, mixed = ctx.file_one(transaction, as, category, from, remember: remember)
                  also += count
                  ignored += 1 if mixed
                end
                filed += 1
              end
            end
            ctx.after_filing
            message = "Filed #{filed} #{'transaction'.pluralize(filed)}."
            message += " #{also} more from the same #{'payee'.pluralize(also)} went along by rule." if also.positive?
            message += " #{ignored} mixed-payee #{ignored == 1 ? 'rule was' : 'rules were'} ignored; split #{ignored == 1 ? 'that transaction' : 'those transactions'} instead." if ignored.positive?
            ctx.ok(message, filed: filed, also_filed: also,
                   transactions: planned.map { |transaction, *| ctx.transaction_json(transaction.reload) })
          end
        end
      end
    end
  end
end
