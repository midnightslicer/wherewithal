# Cash spent (or received), typed in by hand (CashEntry), and changing or
# removing it later. Only cash: other transactions come from the bank.
class CashTransactionsController < ApplicationController
  include BudgetScoped

  before_action :set_transaction, only: [ :edit, :update, :destroy ]

  def new
    @entry = CashEntry.new(budget: current_budget, to: params[:to].to_s)
  end

  def create
    @entry = CashEntry.new(budget: current_budget, **entry_params)
    if @entry.save(by: current_user)
      done("Added #{@entry.transaction.payee}: #{helpers.money(@entry.transaction.amount_cents.abs)} cash#{placed_text}.",
           to: root_path(month: helpers.month_param(@entry.transaction.occurred_on)))
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @entry = CashEntry.from(@transaction)
  end

  def update
    @entry = CashEntry.from(@transaction)
    @entry.assign_attributes(**entry_params)
    if @entry.save(by: current_user)
      done("Saved #{@transaction.payee}.", to: bank_transaction_path(@transaction))
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    BankTransaction.transaction do
      # A cash payment linked to a payback: removing it means it didn't
      # come back after all, so the payback goes back to owing it.
      Payback.where(payment_transaction_id: @transaction.id)
             .update_all(payment_transaction_id: nil, paid_cents: 0, method: nil)
      @transaction.destroy!
    end
    current_budget.broadcast_refresh
    redirect_to bank_transactions_path(month: helpers.month_param(@transaction.occurred_on)), status: :see_other,
                notice: "Removed #{@transaction.payee} (#{helpers.money(@transaction.amount_cents.abs)} cash)."
  end

  private

  def set_transaction
    @transaction = current_budget.bank_transactions.joins(:bank_account).where(bank_accounts: { account_type: "cash" })
                                 .find_by(id: params[:id]) or not_found
  end

  def entry_params
    params.require(:cash_entry).permit(:payee, :amount, :direction, :occurred_on, :to, :note).to_h.symbolize_keys
  end

  def done(message, to:)
    BudgetAlerts.new(current_budget).after_filing
    current_budget.broadcast_refresh
    redirect_to to, notice: message
  end

  def placed_text
    label = @entry.transaction.filing_label
    label ? ", under #{label}" : ", in the tray to sort"
  end
end
