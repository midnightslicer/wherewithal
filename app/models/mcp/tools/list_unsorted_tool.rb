module Mcp
  module Tools
    # The tray: transactions waiting to be filed, newest first.
    class ListUnsortedTool < MCP::Tool
      tool_name "list_unsorted"
      title "List unsorted transactions"
      description "List the transactions waiting in the tray (newest first), with ids, payees, " \
                  "amounts and accounts. File them with file_transaction or file_transactions. " \
                  "limit defaults to 50 and may go up to 200."
      input_schema(
        properties: {
          limit: { type: "integer", description: "How many to return (default 50, maximum 200)." }
        },
        required: []
      )
      annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(limit: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            limit = (limit || 50).to_i.clamp(1, 200)
            rows = ctx.budget.unsorted_transactions.includes(:bank_account, :income_source, :filed_by, :entered_by, slices: :category).limit(limit).to_a
            mixed = ctx.budget.mixed_payees.pluck(:match).to_set
            rows.each { |transaction| transaction.mixed_payee_matches = mixed }
            ctx.ok("#{rows.size} unsorted transaction(s).", transactions: rows.map { ctx.transaction_json(_1) })
          end
        end
      end
    end
  end
end
