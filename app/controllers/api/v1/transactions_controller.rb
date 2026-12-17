# The budget's transactions, as the Activity page lists them, newest first.
# Bank ones come from Mercury and only their filing changes
# (FilingsController); cash is typed in here and can be changed or removed
# (CashEntry, as on the Cash pages).
module Api
  module V1
    class TransactionsController < BaseController
      PER_PAGE = 100
      MAX_PER_PAGE = 500

      before_action :require_change!, only: [ :create, :update, :destroy ]
      before_action :set_cash_transaction, only: [ :update, :destroy ]

      # Filters (all optional): month, or from/to (dates); unsorted=true;
      # filed_as; category_id; account_id; search; include_uncounted=true
      # (cancelled ones, and accounts left out of the budget); limit; page.
      def index
        scope = current_budget.bank_transactions.includes(:bank_account, :category, :filed_by, :entered_by).newest_first
        scope = scope.counted unless boolean_param(:include_uncounted)
        scope = filter(scope)
        limit = (params[:limit].presence || PER_PAGE).to_i.clamp(1, MAX_PER_PAGE)
        page = [ params[:page].to_i, 1 ].max
        rows = scope.offset((page - 1) * limit).limit(limit + 1).to_a
        render json: { transactions: rows.first(limit).map { transaction_json(_1) }, page: page,
                       next_page: (page + 1 if rows.size > limit) }
      end

      def show
        render json: transaction_json(find!(current_budget.bank_transactions, params[:id], "transaction"))
      end

      # Cash spent or received: {payee, amount, direction (out/in), date,
      # file_as + category_id (or leave out for the tray), note}.
      def create
        entry = CashEntry.new(budget: current_budget, **entry_attributes(direction: "out", to: ""))
        save_entry!(entry)
        transaction = entry.transaction
        render_done("Added #{transaction.payee}: #{money(transaction.amount_cents.abs)} cash#{placed_text(transaction)}.",
                    status: :created, transaction: transaction_json(transaction))
      end

      # Changing cash: only what's sent changes.
      def update
        entry = CashEntry.from(@transaction)
        entry.assign_attributes(**entry_attributes)
        save_entry!(entry)
        render_done("Saved #{@transaction.payee}.", transaction: transaction_json(@transaction.reload))
      end

      def destroy
        @transaction.destroy!
        current_budget.broadcast_refresh
        render_done("Removed #{@transaction.payee} (#{money(@transaction.amount_cents.abs)} cash).")
      end

      private

      def filter(scope)
        if params[:from].present? || params[:to].present?
          from = date_param(:from)
          to = date_param(:to)
          scope = scope.where(occurred_on: from..) if from
          scope = scope.where(occurred_on: ..to) if to
        elsif params[:month].present?
          scope = scope.in_month(month_param)
        end
        scope = scope.unsorted if boolean_param(:unsorted)
        if params[:filed_as].present?
          raise Refused, "filed_as must be one of #{BankTransaction::FILED_AS.join(', ')}." unless BankTransaction::FILED_AS.include?(params[:filed_as])

          scope = scope.where(filed_as: params[:filed_as])
        end
        if params[:category_id].present?
          scope = scope.where(filed_as: "category", category: find!(current_budget.all_categories, params[:category_id], "category"))
        end
        scope = scope.where(bank_account: find!(current_budget.bank_accounts, params[:account_id], "account")) if params[:account_id].present?
        if (search = params[:search].to_s.strip.presence)
          like = "%#{BankTransaction.sanitize_sql_like(search.downcase)}%"
          scope = scope.where("LOWER(counterparty_name) LIKE :q OR LOWER(bank_description) LIKE :q OR LOWER(note) LIKE :q", q: like)
        end
        scope
      end

      def set_cash_transaction
        @transaction = find!(current_budget.bank_transactions, params[:id], "transaction")
        return if @transaction.cash?

        raise Refused, "Only cash can be changed or removed: bank transactions come from Mercury. " \
                       "To file one, PUT /api/v1/transactions/#{@transaction.id}/filing."
      end

      # CashEntry's attributes from what was sent; `defaults` for a new one.
      def entry_attributes(**defaults)
        attributes = defaults
        attributes[:payee] = params[:payee].to_s if params.key?(:payee)
        attributes[:note] = params[:note].to_s if params.key?(:note)
        attributes[:occurred_on] = date_param(:date) || raise(Refused, "date isn't a date like 2026-11-24.") if params.key?(:date)
        if params.key?(:direction)
          raise Refused, "direction must be out (spent) or in (received)." unless %w[out in].include?(params[:direction])

          attributes[:direction] = params[:direction]
        end
        amount = money_param(:amount)
        attributes[:amount] = amount if amount
        if params.key?(:file_as)
          as, category = params[:file_as] == "unsorted" ? [ nil, nil ] : filing_target
          attributes[:to] = category ? "category-#{category.id}" : as.to_s
        end
        attributes
      end

      def save_entry!(entry)
        unless entry.save(by: current_user, via: "agent", agent: agent_name)
          raise Refused, "Nothing was saved: #{entry.errors.full_messages.to_sentence}."
        end

        BudgetAlerts.new(current_budget).after_filing
        current_budget.broadcast_refresh
      end

      def placed_text(transaction)
        label = transaction.filing_label
        label ? ", under #{label}" : ", in the tray to sort"
      end
    end
  end
end
