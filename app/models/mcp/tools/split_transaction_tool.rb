module Mcp
  module Tools
    # Cut a bank charge into parts across categories (a receipt's detail).
    # The parts must add up to the charge exactly.
    class SplitTransactionTool < MCP::Tool
      tool_name "split_transaction"
      title "Split a transaction"
      description "Split a bank charge into 2 to 30 slices across categories. Each slice: category_id and " \
                  "amount_cents (signed like the charge: negative for money out) or amount, plus an optional " \
                  "note and receipt items (name, and amount_cents when known). The slices must add up to " \
                  "the charge exactly. Cash can't be split. A refund (money in) may link to its purchase " \
                  "with refund_of_id."
      input_schema(
        properties: {
          transaction_id: { type: "integer", description: "The charge's id." },
          slices: {
            type: "array", description: "The parts, at least 2.",
            items: {
              type: "object",
              properties: {
                category_id: { type: "integer" },
                amount_cents: { type: "integer", description: "Signed like the charge." },
                amount: { type: [ "string", "number" ], description: "Dollars, signed like the charge." },
                note: { type: "string" },
                items: { type: "array", items: { type: "object", properties: { name: { type: "string" }, amount_cents: { type: "integer" } } } }
              },
              required: %w[category_id]
            }
          },
          refund_of_id: { type: "integer", description: "For a refund: the purchase's id." }
        },
        required: %w[transaction_id slices]
      )
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)

      class << self
        def call(transaction_id:, slices:, refund_of_id: nil, server_context:)
          Mcp::Context.new(server_context).handle do |ctx|
            ctx.require_change!
            transaction = ctx.find!(ctx.budget.bank_transactions.includes(:slices), transaction_id, "transaction")
            raise Mcp::Refused, "Cash can't be split. File each cash purchase under one category instead." if transaction.cash?
            raise Mcp::Refused, "Send at least 2 slices to split a transaction." unless slices.is_a?(Array) && slices.size >= 2

            slice_attributes = slices.each_with_index.map do |value, index|
              raise Mcp::Refused, "Split slice #{index + 1} must be an object." unless value.is_a?(Hash)
              raise Mcp::Refused, "Split slice #{index + 1} needs a category_id." if value[:category_id].blank?

              {
                category_id: ctx.find!(ctx.budget.categories, value[:category_id], "category").id,
                amount_cents: signed_cents(ctx, value, index),
                note: value[:note],
                items: item_attributes(ctx, value[:items], index)
              }
            end

            refund_of = ctx.find!(ctx.budget.bank_transactions, refund_of_id, "transaction") if refund_of_id
            if refund_of && (refund_of.id == transaction.id || refund_of.cash? || !refund_of.amount_cents.negative? || !transaction.amount_cents.positive?)
              raise Mcp::Refused, "A refund must be positive and link to a bank charge on this budget."
            end

            transaction.split!(slices: slice_attributes, refund_of: refund_of, by: ctx.user, via: "agent", agent: ctx.agent_name)
            transaction.reload
            ctx.after_filing
            placed = transaction.slices.sort_by { [ _1.position, _1.id ] }
              .map { "#{_1.category.name}: #{ctx.money(_1.amount_cents)}" }.join("; ")
            message = "Split #{transaction.payee} (#{ctx.money(transaction.amount_cents)}): #{placed}."
            message += " Linked as a refund of #{transaction.refund_of.payee} (#{ctx.money(transaction.refund_of.amount_cents)})." if transaction.refund_of_id
            message += " #{transaction.payee} sells everything, so it won't be filed automatically." if transaction.mixed_payee
            ctx.ok(message, transaction: ctx.transaction_json(transaction))
          end
        end

        def signed_cents(ctx, value, index)
          if value.key?(:amount_cents)
            cents = value[:amount_cents].to_s
            raise Mcp::Refused, "Split slice #{index + 1} amount_cents must be a whole number of cents, like -125050." unless cents.match?(/\A-?\d+\z/)

            cents.to_i
          else
            text = value[:amount].to_s.strip
            cents = Money.parse(text.delete_prefix("-"))
            raise Mcp::Refused, "Split slice #{index + 1} has an amount we can't read." if cents.nil?

            text.start_with?("-") ? -cents : cents
          end
        end

        def item_attributes(_ctx, values, index)
          return [] if values.nil?
          raise Mcp::Refused, "Split slice #{index + 1} items must be a list." unless values.is_a?(Array)

          values.each_with_index.map do |value, item_index|
            raise Mcp::Refused, "Item #{item_index + 1} in split slice #{index + 1} must be an object." unless value.is_a?(Hash)

            attributes = { name: value[:name] }
            if value.key?(:amount_cents)
              cents = value[:amount_cents].to_s
              raise Mcp::Refused, "Item #{item_index + 1} amount_cents must be a whole number of cents." unless cents.match?(/\A-?\d+\z/)

              attributes[:amount_cents] = cents.to_i
            end
            attributes
          end
        end
      end
    end
  end
end
