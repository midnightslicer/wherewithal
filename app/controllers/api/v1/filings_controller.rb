# Filing transactions, as dragging them out of the tray does: under a
# category, as income, as a transfer between the budget's own accounts,
# or back to unsorted. `remember` makes a FilingRule, which files the rest
# of the tray from that payee and every later one on arrival.
#
#   PUT    /transactions/:id/filing  {file_as, category_id, remember}
#   DELETE /transactions/:id/filing  back to the tray
#   POST   /filings                  {filings: [{transaction_id, file_as, category_id, remember}, …]}
#
# A batch is checked whole first and saved in one go: all or nothing.
module Api
  module V1
    class FilingsController < BaseController
      MAX_BATCH = 200

      before_action :require_change!

      def update
        transaction = find!(current_budget.bank_transactions, params[:transaction_id], "transaction")
        if params[:file_as].to_s == "unsorted"
          return destroy
        end

        as, category = filing_target
        also, remembered = file(transaction, as, category, remember: boolean_param(:remember))
        after_filing
        message = "Filed #{transaction.payee} (#{money(transaction.amount_cents)}) under #{transaction.filing_label}."
        message += " #{also} other#{'s' unless also == 1} from them went there too." if also.positive?
        message += " Later ones will go there too." if remembered && also.zero?
        render_done(message, transaction: transaction_json(transaction), also_filed: also)
      end

      def destroy
        transaction = find!(current_budget.bank_transactions, params[:transaction_id], "transaction")
        transaction.unfile!
        current_budget.broadcast_refresh
        render_done("#{transaction.payee} is back in the tray.", transaction: transaction_json(transaction))
      end

      def batch
        items = params.require(:filings)
        raise Refused, "filings must be a list." unless items.is_a?(Array)
        raise Refused, "At most #{MAX_BATCH} filings at once." if items.size > MAX_BATCH

        planned = items.each_with_index.map { |item, index| plan_one(item, index) }
        filed = also = 0
        BankTransaction.transaction do
          planned.each do |transaction, as, category, remember|
            if as == "unsorted"
              transaction.unfile!
            else
              count, = file(transaction, as, category, remember: remember)
              also += count
            end
            filed += 1
          end
        end
        after_filing
        message = "Filed #{filed} #{'transaction'.pluralize(filed)}."
        message += " #{also} more from the same #{'payee'.pluralize(also)} went along by rule." if also.positive?
        render_done(message, filed: filed, also_filed: also,
                             transactions: planned.map { |transaction, *| transaction_json(transaction.reload) })
      end

      private

      # [transaction, as, category, remember] for one item, or Refused
      # naming which one is wrong.
      def plan_one(item, index)
        item = item.respond_to?(:permit) ? item.permit(:transaction_id, :file_as, :category_id, :remember) : {}
        transaction = find!(current_budget.bank_transactions, item[:transaction_id], "transaction")
        return [ transaction, "unsorted", nil, false ] if item[:file_as].to_s == "unsorted"

        as, category = filing_target(item[:file_as], item[:category_id])
        [ transaction, as, category, ActiveModel::Type::Boolean.new.cast(item[:remember]) || false ]
      rescue Refused => error
        raise Refused.new("Nothing was filed. Filing #{index + 1} (transaction #{item[:transaction_id].inspect}): #{error.message}", status: error.status)
      end

      # Returns [how many more a new rule filed, whether a rule was made].
      def file(transaction, as, category, remember:)
        transaction.file!(as: as, category: category, by: current_user, via: "agent", agent: agent_name)
        return [ 0, false ] unless remember && FilingRule.learn(transaction, by: current_user, agent: agent_name)

        [ FilingRule.apply(current_budget, current_budget.unsorted_transactions.to_a), true ]
      end

      def after_filing
        BudgetAlerts.new(current_budget).after_filing
        current_budget.broadcast_refresh
      end
    end
  end
end
