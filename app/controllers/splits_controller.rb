# A transaction's parts, edited together: the whole amount must be divided
# exactly. One part is an ordinary category filing; two or more make a split.
# The tray opens the editor in a lazy Turbo frame so its cards stay light.
class SplitsController < ApplicationController
  include BudgetScoped

  before_action :set_transaction
  before_action :refuse_cash
  before_action :set_editor

  def new
    @slices = draft_slices
    render_editor
  end

  def create
    save
  end

  def edit
    @slices = draft_slices
    render_editor
  end

  def update
    save
  end

  private

  def set_transaction
    @transaction = current_budget.bank_transactions.includes(:paybacks).find_by(id: params[:transaction_id]) or not_found
  end

  def refuse_cash
    return unless @transaction.cash?

    redirect_to bank_transaction_path(@transaction),
      notice: "Cash transactions are filed on their own page and can't be split.", status: :see_other
  end

  def set_editor
    @categories = current_budget.timeline.categories_for(@transaction.occurred_on)
    @other_categories = (current_budget.categories - @categories).index_by(&:id)
    @refund_candidates = refund_candidates
    @return_to = params[:return_to].to_s == "transaction" ? bank_transaction_path(@transaction) : root_path
    # The tray's sheet asks through its frame; the editor's own page doesn't.
    @in_tray = request.headers["Turbo-Frame"] == "split_editor"
  end

  def draft_slices
    if @transaction.draft_slices? || @transaction.split?
      @transaction.slices.map { |slice| slice_attributes(slice) }
    elsif @transaction.filed_as == "category" && @transaction.single_category
      [ slice_attributes(@transaction.slices.first) ]
    else
      [ slice_attributes() ]
    end
  end

  # The tray asks for just the editor; a direct visit (including one with
  # JavaScript switched off) gets the whole page around it.
  def render_editor(status: nil)
    if @in_tray
      render partial: "shared/split_editor", status: status
    else
      render :edit, status: status
    end
  end

  def slice_attributes(slice = nil)
    return { category_id: nil, amount_cents: nil, note: nil, items: [] } if slice.nil?

    hash = slice.is_a?(Hash) ? slice : {
      category_id: slice.category_id, amount_cents: slice.amount_cents,
      note: slice.note, items: slice.items
    }
    {
      category_id: hash[:category_id] || hash["category_id"],
      amount_cents: hash[:amount_cents] || hash["amount_cents"],
      note: hash[:note] || hash["note"],
      items: (hash[:items] || hash["items"] || []).map { |item| item.symbolize_keys.slice(:name, :amount_cents) }
    }
  end

  def save
    submitted = indexed_values(params[:slices])
    @slices = submitted.map { |slice| slice_permitted(slice) }
    # Keep a selected refund in the picker when a no-JavaScript add/remove
    # round-trips through the editor. Nothing is saved until split! below.
    @transaction.refund_of = current_refund
    @slices = copied_refund_slices if @slices.empty? && params[:refund_of_id].present?
    return adjust_slices if params[:add_slice] || params[:add_item] || params[:remove_item] || params[:remove_slice]

    @transaction.split!(slices: @slices, refund_of: current_refund, by: current_user)
    BudgetAlerts.new(current_budget).after_filing
    current_budget.broadcast_refresh
    message = "Filed #{@transaction.payee}: #{@transaction.filing_label}."
    respond_to do |format|
      # From the tray: the sheet closes itself once this succeeds, and this
      # refresh (with no request id, so it isn't skipped as our own) brings
      # the tray up to date.
      if @in_tray
        format.turbo_stream do
          flash.now[:notice] = message
          render turbo_stream: [ turbo_stream.prepend("flash", helpers.flash_message(message, :notice)),
                                 turbo_stream.refresh(request_id: nil) ]
        end
      end
      format.html { redirect_to @return_to, notice: message, status: :see_other }
    end
  rescue ActiveRecord::RecordInvalid
    render_editor(status: :unprocessable_content)
  end

  # Without JavaScript, adding or removing a part comes back to the same
  # editor, keeping everything already typed.
  def adjust_slices
    if params[:remove_slice]
      index = form_index(params[:remove_slice])
      unless index && index < @slices.size && @slices.size > 1
        return adjustment_error("That part isn't there anymore. Nothing was changed.")
      end
      @slices.delete_at(index)
    end

    if params[:add_slice]
      if @slices.size >= TransactionSlice::MAX_PER_TRANSACTION
        return adjustment_error("A transaction can have at most #{TransactionSlice::MAX_PER_TRANSACTION} parts.")
      end
      @slices << slice_attributes()
    elsif params[:add_item]
      index = form_index(params[:add_item])
      unless index && index < @slices.size
        return adjustment_error("That part isn't there anymore. Nothing was changed.")
      end
      if @slices[index][:items].size >= TransactionSlice::MAX_ITEMS
        return adjustment_error("A part can have at most #{TransactionSlice::MAX_ITEMS} receipt items.")
      end
      @slices[index][:items] << { name: nil, amount_cents: nil }
    elsif params[:remove_item]
      indexes = params[:remove_item].to_s.split(":", -1).map { form_index(_1) }
      index, item_index = indexes
      unless indexes.size == 2 && index && item_index && index < @slices.size && item_index < @slices[index][:items].size
        return adjustment_error("That receipt item isn't there anymore. Nothing was changed.")
      end
      @slices[index][:items].delete_at(item_index)
    end
    render_editor(status: :unprocessable_content)
  end

  def form_index(value)
    return nil unless value.to_s.match?(/\A\d+\z/)

    Integer(value.to_s, 10)
  rescue ArgumentError, TypeError
    nil
  end

  def adjustment_error(message)
    @transaction.errors.add(:base, message)
    render_editor(status: :unprocessable_content)
  end

  def slice_permitted(slice)
    unless slice.respond_to?(:to_unsafe_h) || slice.is_a?(Hash)
      @transaction.errors.add(:base, "One of the parts wasn't filled in properly. Nothing was changed.")
      return slice_attributes()
    end
    slice = slice.respond_to?(:to_unsafe_h) ? slice.to_unsafe_h.symbolize_keys : slice.symbolize_keys
    attributes = slice.slice(:category_id, :amount_cents, :amount, :note)
    attributes[:amount_cents] = parse_slice_cents(attributes[:amount_cents] || attributes.delete(:amount))
    attributes[:items] = indexed_values(slice[:items]).map do |item|
      unless item.respond_to?(:to_unsafe_h) || item.is_a?(Hash)
        @transaction.errors.add(:base, "One of the receipt items wasn't filled in properly. Nothing was changed.")
        next { name: nil, amount_cents: nil }
      end
      item = item.respond_to?(:to_unsafe_h) ? item.to_unsafe_h.symbolize_keys : item.symbolize_keys
      { name: item[:name], amount_cents: item_cents(item[:amount_cents]) }.compact
    end
    attributes
  end

  def indexed_values(values)
    values = values.to_unsafe_h if values.respond_to?(:to_unsafe_h)
    return values if values.is_a?(Array)
    return [] unless values.is_a?(Hash)

    values.sort_by { |index, _| index.to_i }.map(&:last)
  end

  # The web editor asks for magnitudes; the charge decides their sign. The
  # API still accepts explicit signed cents, and receipt item amounts keep
  # whatever sign the receipt gave them.
  def parse_slice_cents(value)
    cents = parse_cents(value)
    return cents unless cents.is_a?(Integer)

    cents.abs * (@transaction.amount_cents.negative? ? -1 : 1)
  end

  # Form money is dollars, with the same sign as its transaction. Unreadable
  # text stays put so the model refuses it and the editor shows it again.
  def parse_cents(value)
    return value if value.nil? || value.is_a?(Integer)

    text = value.to_s.strip
    sign = text.start_with?("-") ? -1 : 1
    parsed = Money.parse(text.delete_prefix("-"))
    parsed ? parsed * sign : value
  end

  # Receipt items aren't typed here: their hidden fields carry the stored
  # cents, not dollars. No amount stays no amount.
  def item_cents(value)
    return if value.blank?

    value.to_s.match?(/\A-?\d+\z/) ? value.to_i : value
  end

  # The purchase the picker names. Without a picker on the form, the link
  # stays as it is.
  def current_refund
    return @transaction.refund_of unless params.key?(:refund_of_id)
    return if params[:refund_of_id].blank?

    current_budget.bank_transactions.find_by!(id: params[:refund_of_id])
  end

  def copied_refund_slices
    original = current_refund or return []
    original.slices.map do |slice|
      attributes = slice_attributes(slice)
      attributes[:amount_cents] *= -1 if attributes[:amount_cents] * @transaction.amount_cents < 0
      attributes
    end
  end

  # Recent charges from this same place, for linking money back to the
  # purchase it refunds, and the one it's linked to now however old it is.
  # Always scoped to this budget, even for an admin.
  def refund_candidates
    recent = @transaction.return_candidates.includes(:slices).to_a
    [ *recent, @transaction.refund_of ].compact.uniq
  end
end
