# Filing transactions, as dragging them out of the tray does: under a
# category, as income, as a transfer between the budget's own accounts,
# or back to unsorted. `remember` makes a FilingRule, which files the rest
# of the tray from that payee and every later one on arrival.
#
#   PUT    /transactions/:id/filing  {file_as, category_id, income_from, remember}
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
        transaction = find!(current_budget.bank_transactions.includes(:bank_account, slices: :category), params[:transaction_id], "transaction")
        if params[:file_as].to_s == "unsorted"
          return destroy
        end

        as, category, income_from = filing_target
        also, remembered = file(transaction, as, category, income_from, remember: boolean_param(:remember))
        after_filing
        message = "Filed #{transaction.payee} (#{money(transaction.amount_cents)}) under #{transaction.filing_label}."
        message += " #{also} other#{'s' unless also == 1} from them went there too." if also.positive?
        message += " Later ones will go there too." if remembered && also.zero?
        if boolean_param(:remember) && !remembered
          message += " No rule was made: #{transaction.payee} sells everything, so it won't be filed automatically. Split its transactions instead."
        end
        render_done(message, transaction: transaction_json(transaction), also_filed: also)
      end

      def destroy
        transaction = find!(current_budget.bank_transactions.includes(:bank_account, slices: :category), params[:transaction_id], "transaction")
        transaction.unfile!
        current_budget.broadcast_refresh
        render_done("#{transaction.payee} is back in the tray.", transaction: transaction_json(transaction))
      end

      def batch
        items = params.require(:filings)
        raise Refused, "filings must be a list." unless items.is_a?(Array)
        raise Refused, "At most #{MAX_BATCH} filings at once." if items.size > MAX_BATCH

        planned = []
        filed = also = ignored = 0
        BankTransaction.transaction do
          # Read in here, so nobody can file one in between (BankTransaction#read_again).
          preload(items)
          planned = items.each_with_index.map { |item, index| plan_one(item, index) }
          planned.each do |transaction, as, category, income_from, remember|
            if as == "unsorted"
              transaction.unfile!
            else
              count, made_rule, mixed = file(transaction, as, category, income_from, remember: remember)
              also += count
              ignored += 1 if mixed
            end
            filed += 1
          end
        end
        after_filing
        saved = load_transactions(planned.map { |transaction, *| transaction.id })
        message = "Filed #{filed} #{'transaction'.pluralize(filed)}."
        message += " #{also} more from the same #{'payee'.pluralize(also)} went along by rule." if also.positive?
        message += " #{ignored} mixed-payee #{ignored == 1 ? 'rule was' : 'rules were'} ignored; split #{ignored == 1 ? 'that transaction' : 'those transactions'} instead." if ignored.positive?
        render_done(message, filed: filed, also_filed: also,
                             transactions: planned.map { |transaction, *| transaction_json(saved.fetch(transaction.id)) })
      end

      private

      # What a batch refers to, read together rather than item by item.
      def preload(items)
        current_budget.categories.load
        current_budget.income_sources.load
        @transactions = load_transactions(items.filter_map { |item| item[:transaction_id].to_s.to_i if item.respond_to?(:permit) })
        @transactions.each_value { _1.just_read = true }
      end

      # Id => transaction, with what transaction_json reads. Filing never
      # changes which payees are mixed.
      def load_transactions(ids)
        @mixed_payees ||= current_budget.mixed_payees.pluck(:match).to_set
        current_budget.bank_transactions.includes(:bank_account, :income_source, :filed_by, :entered_by, slices: :category,
                                                paybacks: :payment_transaction)
                      .where(id: ids).each { _1.mixed_payee_matches = @mixed_payees }.index_by(&:id)
      end

      # [transaction, as, category, income_from, remember] for one item, or Refused
      # naming which one is wrong.
      def plan_one(item, index)
        item = item.respond_to?(:permit) ? item.permit(:transaction_id, :file_as, :category_id, :income_from, :remember) : {}
        transaction = @transactions[item[:transaction_id].to_s.to_i] or
          raise Refused.new("No transaction #{item[:transaction_id]} in this budget.", status: :not_found)
        return [ transaction, "unsorted", nil, nil, false ] if item[:file_as].to_s == "unsorted"

        as, category, income_from = filing_target(item[:file_as], item[:category_id], item[:income_from])
        [ transaction, as, category, income_from, ActiveModel::Type::Boolean.new.cast(item[:remember]) || false ]
      rescue Refused => error
        raise Refused.new("Nothing was filed. Filing #{index + 1} (transaction #{item[:transaction_id].inspect}): #{error.message}", status: error.status)
      end

      # Returns [how many more a new rule filed, whether a rule was made,
      # whether a mixed payee kept us from making one].
      def file(transaction, as, category, income_from, remember:)
        transaction.file!(as: as, category: category, income_from: income_from, by: current_user, via: "agent", agent: agent_name)
        if remember && transaction.mixed_payee
          return [ 0, false, true ]
        end

        rule = FilingRule.learn(transaction, by: current_user, agent: agent_name) if remember
        return [ 0, false, false ] unless rule

        # A batch's own rows, where the rule reaches them: one filed here
        # and then again by its own item would keep both slices.
        tray = current_budget.unsorted_transactions.map { |waiting| @transactions&.fetch(waiting.id, nil) || waiting }
        [ FilingRule.apply(current_budget, tray), true, false ]
      end

      def after_filing
        BudgetAlerts.new(current_budget).after_filing
        current_budget.broadcast_refresh
      end
    end
  end
end
