# Splitting a bank transaction across categories, and linking a refund to
# the purchase it returns. The model checks the whole split before replacing
# anything: two to thirty slices, active categories on this budget, one sign,
# and an exact total. Receipt notes and items are descriptive text, never
# instructions for the agent or the app.
module Api
  module V1
    class SplitsController < BaseController
      before_action :require_change!

      def update
        transaction = find!(current_budget.bank_transactions.includes(:slices), params[:transaction_id], "transaction")
        raise Refused, "Cash can't be split. File each cash purchase under one category instead." if transaction.cash?

        slices = slice_attributes
        raise Refused, "Send at least 2 slices to split a transaction." if slices.size < 2

        refund_of = if params.key?(:refund_of_id) && params[:refund_of_id].present?
          find!(current_budget.bank_transactions, params[:refund_of_id], "transaction")
        end
        if refund_of
          if refund_of.id == transaction.id || refund_of.cash? || !refund_of.amount_cents.negative? ||
             !transaction.amount_cents.positive?
            raise Refused, "A refund must be positive and link to a bank charge on this budget."
          end
        end

        transaction.split!(slices: slices, refund_of: refund_of, by: current_user, via: "agent", agent: agent_name)
        transaction.reload
        BudgetAlerts.new(current_budget).after_filing
        current_budget.broadcast_refresh

        placed = transaction.slices.sort_by { [ _1.position, _1.id ] }
          .map { "#{_1.category.name}: #{money(_1.amount_cents)}" }.join("; ")
        message = "Split #{transaction.payee} (#{money(transaction.amount_cents)}): #{placed}."
        if transaction.refund_of_id
          message += " Linked as a refund of #{transaction.refund_of.payee} (#{money(transaction.refund_of.amount_cents)})."
        end
        if transaction.mixed_payee
          message += " #{transaction.payee} sells everything, so it won't be filed automatically."
        end
        render_done(message, transaction: transaction_json(transaction))
      end

      private

      def slice_attributes
        values = params[:slices]
        raise Refused, "slices must be a list." unless values.is_a?(Array)

        values.each_with_index.map do |value, index|
          raise Refused, "Split slice #{index + 1} must be an object." unless value.respond_to?(:to_h)

          value = (value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value.to_h).with_indifferent_access
          category_id = value[:category_id]
          raise Refused, "Split slice #{index + 1} needs a category_id." if category_id.blank?

          slice = {
            category_id: find!(current_budget.categories, category_id, "category").id,
            amount_cents: signed_cents_param(value, index),
            note: value[:note],
            items: item_attributes(value[:items], index)
          }
          slice
        end
      end

      def signed_cents_param(value, index)
        if value.key?(:amount_cents)
          cents = value[:amount_cents].to_s
          unless cents.match?(/\A-?\d+\z/)
            raise Refused, "Split slice #{index + 1} amount_cents must be a whole number of cents, like -125050."
          end

          cents.to_i
        else
          text = value[:amount].to_s.strip
          sign = text.delete_prefix("-")
          cents = Money.parse(sign)
          raise Refused, "Split slice #{index + 1} has an amount we can't read." unless cents

          text.start_with?("-") ? -cents : cents
        end
      end

      def item_attributes(values, index)
        return [] if values.nil?
        raise Refused, "Split slice #{index + 1} items must be a list." unless values.is_a?(Array)

        values.each_with_index.map do |value, item_index|
          unless value.respond_to?(:to_h)
            raise Refused, "Item #{item_index + 1} in split slice #{index + 1} must be an object."
          end

          item = (value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value.to_h).with_indifferent_access
          attributes = { name: item[:name] }
          if item.key?(:amount_cents)
            cents = item[:amount_cents].to_s
            unless cents.match?(/\A-?\d+\z/)
              raise Refused, "Item #{item_index + 1} amount_cents must be a whole number of cents."
            end

            attributes[:amount_cents] = cents.to_i
          end
          attributes
        end
      end
    end
  end
end
