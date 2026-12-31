# Who is paying back part of a charge you paid for everyone (Payback):
# added from the charge's page, changed on a page of its own. A payback
# moves no money by itself, and the charge can stay in the tray while
# people pay back: linked payments wait with it there, and filing the
# charge under one category files them with it (BankTransaction#file!),
# so the month counts only your share. Until then, or when nothing is
# paid, it just keeps the list of who still owes you.
class PaybacksController < ApplicationController
  include BudgetScoped

  before_action :set_charge
  before_action :set_payback, only: [ :edit, :update, :destroy ]
  before_action :refuse_unchargeable, only: [ :create ]

  def create
    @payback = Payback.new(budget: current_budget, bank_transaction: @transaction)
    if save_payback(@payback)
      done(@payback)
      redirect_to bank_transaction_path(@transaction), status: :see_other,
                    notice: payback_message(@payback, added: true)
    else
      set_show_context
      render "bank_transactions/show", status: :unprocessable_content
    end
  end

  def edit
    @payment_candidates = payment_candidates
  end

  def update
    if save_payback(@payback)
      done(@payback)
      redirect_to bank_transaction_path(@transaction), status: :see_other,
                    notice: payback_message(@payback)
    else
      @payment_candidates = payment_candidates
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    payment = @payback.payment_transaction
    BankTransaction.transaction do
      payment&.unfile!
      @payback.destroy!
    end
    current_budget.broadcast_refresh
    notice =
      if payment
        "Removed #{@payback.name}'s payback. Their #{helpers.money(payment.amount_cents.abs)} is back in the tray to sort."
      else
        "Removed #{@payback.name}'s payback."
      end
    redirect_to bank_transaction_path(@transaction), status: :see_other, notice: notice
  end

  private

  def set_charge
    @transaction = current_budget.bank_transactions.includes(:slices).find_by(id: params[:transaction_id]) or not_found
  end

  def set_payback
    @payback = @transaction.paybacks.find_by(id: params[:id]) or not_found
  end

  def refuse_unchargeable
    return if Payback.chargeable?(@transaction)

    redirect_to bank_transaction_path(@transaction), status: :see_other,
                  notice: "Paybacks go on charges waiting in the tray or filed under a category, not on #{@transaction.payee} as it stands."
  end

  def done(payback)
    BudgetAlerts.new(current_budget).after_filing
    current_budget.broadcast_refresh
  end

  def payback_message(payback, added: false)
    if payback.paid?
      "#{payback.name} paid #{helpers.money(payback.owed_cents)} back for #{@transaction.payee}."
    elsif payback.partly_paid?
      "#{added ? 'Recorded' : 'Saved'} #{helpers.money(payback.paid_cents)} of #{payback.name}'s #{helpers.money(payback.owed_cents)} for #{@transaction.payee}."
    else
      "#{added ? 'Added' : 'Saved'} #{payback.name}: #{helpers.money(payback.owed_cents)} still to come for #{@transaction.payee}."
    end
  end

  # Money-in transactions waiting in the tray that a payment could be: on
  # this budget, counted, not already someone else's payment, around the
  # charge's date. A payment typed in as cash is added, not picked.
  def payment_candidates
    used = current_budget.paybacks.where.not(payment_transaction_id: nil).where.not(id: @payback&.id).pluck(:payment_transaction_id)
    current_budget.bank_transactions.counted.unsorted.where(amount_cents: 1..)
              .where(occurred_on: (@transaction.occurred_on - 7.days)..(Date.current + 1.day))
              .where.not(id: @transaction.id).where.not(id: used).newest_first.limit(50).to_a
  end

  # Saves the payback, linking (and filing) a payment when one is picked or
  # added as cash. Everything rolls back together: a failed save leaves the
  # payback, the payment and its filing exactly as they were.
  def save_payback(payback)
    params.require(:payback)
    # What was typed, so a failed save shows the form as it was.
    @form = params[:payback].respond_to?(:to_unsafe_h) ? params[:payback].to_unsafe_h : params[:payback].to_h
    parsed = parse_amounts(payback)
    return false unless parsed

    cash_payment = boolean_param(params[:payback][:add_cash_payment])
    payment_id = params[:payback][:payment_transaction_id].to_s.presence
    if cash_payment && payment_id
      payback.errors.add(:base, "Pick one: a payment already in the tray, or add it as cash.")
      return false
    end
    if cash_payment && parsed[:paid].zero?
      payback.errors.add(:paid_cents, "is needed to add a cash payment")
      return false
    end

    old_payment = payback.persisted? ? payback.payment_transaction : nil
    saved = false
    begin
      BankTransaction.transaction do
        payback.assign_attributes(name: params[:payback][:name], owed_cents: parsed[:owed],
                                  paid_cents: parsed[:paid], note: params[:payback][:note])
        payback.method = parsed[:paid].positive? ? params[:payback][:method].presence : nil

        if cash_payment
          old_payment&.unfile!
          cash = create_cash_payment(payback, parsed[:paid], parsed[:date])
          raise ActiveRecord::Rollback unless cash

          payback.payment_transaction = cash
          payback.paid_cents = parsed[:paid]
          payback.method = "cash"
        elsif payment_id
          payment = current_budget.bank_transactions.counted.unsorted.where(amount_cents: 1..).find_by(id: payment_id)
          unless payment
            payback.errors.add(:payment_transaction, "isn't a payment waiting in the tray")
            raise ActiveRecord::Rollback
          end

          old_payment&.unfile! if old_payment && old_payment.id != payment.id
          payback.payment_transaction = payment
          payback.paid_cents = payment.amount_cents.abs
          payback.method = params[:payback][:method].presence || (payment.cash? ? "cash" : "bank")
        else
          old_payment&.unfile!
          payback.payment_transaction = nil
        end

        payback.save!
        file_linked_payment(payback.payment_transaction)
        saved = true
      end
    rescue ActiveRecord::RecordInvalid
      saved = false
    end
    saved
  end

  # A cash payment, typed in as money received from this person. Filed
  # under the charge's one category when the charge is filed, or left in
  # the tray with it when it isn't (or is split: no one category to offset).
  def create_cash_payment(payback, paid_cents, date)
    entry = CashEntry.new(budget: current_budget, payee: payback.name.to_s, amount: Money.format_plain(paid_cents),
                          direction: "in", occurred_on: date,
                          to: (@transaction.single_category ? "category-#{@transaction.single_category.id}" : ""),
                          note: "Payback for #{@transaction.payee}")
    return entry.transaction if entry.save(by: current_user)

    payback.errors.add(:base, entry.errors.full_messages.to_sentence)
    nil
  end

  # A picked payment that is still in the tray goes under the charge's one
  # category, so it offsets the charge in the month — when the charge is
  # filed. An unsorted or split charge leaves it in the tray until then.
  def file_linked_payment(payment)
    return if payment.nil? || payment.filed_as.present? || @transaction.single_category.nil?

    payment.file!(as: "category", category: @transaction.single_category, by: current_user)
  end

  def parse_amounts(payback)
    raw_owed = params[:payback][:owed].to_s.strip
    raw_paid = params[:payback][:paid].to_s.strip
    owed = raw_owed.blank? ? nil : Money.parse(raw_owed)
    paid = raw_paid.blank? ? 0 : Money.parse(raw_paid)
    date = params[:payback][:occurred_on].presence ? Date.iso8601(params[:payback][:occurred_on].to_s) : Date.current
    payback.errors.add(:owed_cents, "is needed") if raw_owed.blank?
    payback.errors.add(:owed_cents, "isn't an amount we can read (try 20 or $20.50)") if raw_owed.present? && owed.nil?
    payback.errors.add(:paid_cents, "isn't an amount we can read (try 20 or $20.50)") if raw_paid.present? && paid.nil?
    return nil if payback.errors.any?

    { owed: owed, paid: paid, date: date }
  rescue Date::Error
    payback.errors.add(:base, "That date isn't one we can read.")
    nil
  end

  def boolean_param(value) = ActiveModel::Type::Boolean.new.cast(value)

  # What BankTransactionsController#show sets, so a failed add can show the
  # charge's page again with the form as it was typed.
  def set_show_context
    @rule = current_budget.filing_rules.find_by(match: @transaction.match_key)
    @mixed_payee = @transaction.mixed_payee
    @return_to = bank_transaction_path(@transaction)
    @paybacks = ordered_paybacks
    @payment_candidates = payment_candidates
  end

  # Still to come first, then by name: who hasn't paid is the point.
  def ordered_paybacks
    @transaction.paybacks.includes(:payment_transaction).to_a
                .sort_by { |payback| [ payback.paid? ? 1 : 0, payback.name.to_s.downcase ] }
  end
end
