# Filing one transaction: dropped on a category (or Income, or Transfer)
# from the tray or the Activity page, or chosen from its menu. With
# "Do this every time" ticked (`remember`), later ones from the same payee
# are filed the same way on arrival (FilingRule).
#
# The tray posts with fetch and wants a turbo stream back: the flash and
# the refreshed tray and category cards, so the drop lands at once.
class FilingsController < ApplicationController
  include BudgetScoped

  before_action :set_transaction

  def create
    as, category_id = target
    category = current_budget.categories.find_by(id: category_id) if as == "category"
    return not_found if as == "category" && category.nil?
    income_from = income_box(category_id) if as == "income"
    return not_found if as == "income" && category_id.present? && income_from.nil?
    return head(:unprocessable_content) unless BankTransaction::FILED_AS.include?(as)

    @transaction.file!(as: as, category: category, income_from: income_from, by: current_user)
    remembered = remember? && !@transaction.mixed_payee && FilingRule.learn(@transaction, by: current_user)
    also = remembered ? FilingRule.apply(current_budget, current_budget.unsorted_transactions.to_a) : 0
    BudgetAlerts.new(current_budget).after_filing
    current_budget.broadcast_refresh

    message = "Filed #{@transaction.payee} under #{@transaction.filing_label}."
    message += " #{helpers.pluralize(also, 'other')} from them went there too." if also.positive?
    message += " Later ones will go there too." if remembered && also.zero?
    if remember? && @transaction.mixed_payee
      message += " This place sells everything, so remembering was ignored."
    end
    respond(message)
  end

  # Back to the tray.
  def destroy
    @transaction.unfile!
    current_budget.broadcast_refresh
    # Off to the tray, where it's waiting to be sorted again.
    redirect_to root_path, notice: "#{@transaction.payee} is back in the tray.", status: :see_other
  end

  private

  def set_transaction
    @transaction = current_budget.bank_transactions.includes(:paybacks).find_by(id: params[:id]) or not_found
  end

  # An IncomeSource, :other, or nil.
  def income_box(id)
    id == "other" ? :other : current_budget.income_sources.find_by(id: id)
  end

  # Either `as` (+ `category_id`, or `income_from`: a source's id or "other")
  # from a drop, or `to` (BankTransaction#filed_to) from the menu.
  def target
    if params[:to].present?
      as, id = params[:to].to_s.split("-", 2)
      [ as, id ]
    else
      [ params[:as].to_s, params[:as] == "income" ? params[:income_from] : params[:category_id] ]
    end
  end

  def remember?
    ActiveModel::Type::Boolean.new.cast(params[:remember])
  end

  def respond(message, kind = :notice)
    respond_to do |format|
      format.turbo_stream do
        flash.now[kind] = message
        render turbo_stream: [
          turbo_stream.prepend("flash", helpers.flash_message(message, kind)),
          # The tray sends Turbo's request id, so the live refresh this
          # filing broadcasts to the budget is skipped on this page; this
          # one (with no id, so it isn't skipped too) is the only refresh.
          turbo_stream.refresh(request_id: nil)
        ]
      end
      format.html { redirect_back_or_to root_path, flash: { kind => message }, status: :see_other }
    end
  end
end
