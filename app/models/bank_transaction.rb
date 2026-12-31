# Money in or out of one of the budget's bank accounts, or cash.
# `amount_cents` keeps Mercury's sign: negative is money going out. The
# columns are named for Mercury, the first bank: `mercury_id` is the bank's
# own id for it (Plaid's, for a bank read through Plaid; "cash-…" for cash)
# and `mercury_category` the bank's own category.
#
# A new one waits in the sorting tray (`filed_as` nil) until someone drags
# it into a category, splits a charge, or marks it income or a transfer.
# Every category filing has one or more slices; slices are the only source
# of category spending. An unfiled transaction may keep a split's slices as
# a draft after unfiling or when the bank changes the charge's amount.
class BankTransaction < ApplicationRecord
  include RefreshesBudget

  FILED_AS = %w[category income transfer].freeze
  FILED_VIA = %w[person rule agent].freeze
  # Statuses that never moved money: they're kept but not counted.
  VOID = %w[cancelled failed reversed blocked].freeze

  belongs_to :budget
  belongs_to :bank_account
  belongs_to :entered_by, class_name: "User", optional: true # who typed it in (cash)
  belongs_to :filed_by, class_name: "User", optional: true
  # Which income it is (only when filed as income); `other_income` is a gift
  # and the like, and neither is income from before there was a choice.
  belongs_to :income_source, optional: true
  belongs_to :refund_of, class_name: "BankTransaction", optional: true

  has_many :slices, -> { order(:position, :id) }, class_name: "TransactionSlice", dependent: :delete_all,
           inverse_of: :bank_transaction, autosave: true
  has_many :returns, class_name: "BankTransaction", foreign_key: :refund_of_id, dependent: :nullify
  # People paying back part of this charge, and the payback this one is
  # the payment for (a linked cash or bank payment).
  has_many :paybacks, dependent: :delete_all, inverse_of: :bank_transaction
  has_one :payback_as_payment, class_name: "Payback", foreign_key: :payment_transaction_id, dependent: :nullify,
           inverse_of: :payment_transaction

  validates :mercury_id, presence: true, uniqueness: { scope: :budget_id }
  validates :filed_as, inclusion: { in: FILED_AS }, allow_nil: true
  validates :filed_via, inclusion: { in: FILED_VIA }, allow_nil: true
  validate :slices_match_filing
  validate :refund_is_on_this_budget

  scope :counted, -> { where.not(status: VOID).where(bank_account_id: BankAccount.counted.select(:id)) }
  scope :unsorted, -> { where(filed_as: nil) }
  scope :filed, -> { where.not(filed_as: nil) }
  scope :newest_first, -> { order(occurred_at: :desc, id: :desc) }
  scope :in_month, ->(month) { where(occurred_on: month.beginning_of_month..month.end_of_month) }
  scope :spending, -> { where(filed_as: "category") }
  scope :with_category, ->(id) { spending.where(id: TransactionSlice.where(category_id: id).select(:bank_transaction_id)) }
  # An IncomeSource, or :other for other income.
  scope :income_from, ->(from) { where(filed_as: "income").where(from == :other ? { other_income: true } : { income_source_id: from.id }) }
  scope :search, ->(term) {
    term = term.to_s.strip
    return none if term.blank?

    needle = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
    # Receipt items are JSON: look in their names, not the whole text (every
    # item would match "name").
    slice_ids = TransactionSlice.where(<<~SQL.squish, needle: needle).select(:bank_transaction_id)
      note LIKE :needle OR EXISTS (
        SELECT 1 FROM json_each(transaction_slices.items) WHERE json_extract(json_each.value, '$.name') LIKE :needle
      )
    SQL
    where("counterparty_name LIKE :needle OR bank_description LIKE :needle OR note LIKE :needle", needle: needle)
      .or(where(id: slice_ids))
  }

  def money_in? = amount_cents.positive?
  def cash? = bank_account&.cash?
  def pending? = status == "pending"
  def void? = VOID.include?(status)
  def sorted? = filed_as.present?

  # Who to call it: the counterparty, else the bank's line.
  def payee
    counterparty_name.presence || bank_description.presence || "Unknown"
  end

  # What FilingRule matches on: the payee, lowercased, without the
  # "••4821" or store numbers that change from one charge to the next. A
  # name that is nothing but numbers ("1099") is matched whole.
  def self.match_key(name)
    name = name.to_s.downcase
    key = name.gsub(/[•*#]+\s*\d+/, " ").gsub(/\d{3,}/, " ").squish
    (key.presence || name.squish).first(120)
  end

  def match_key
    self.class.match_key(payee)
  end

  def mixed_payee
    return @mixed_payee_matches.include?(match_key) if defined?(@mixed_payee_matches)

    budget.mixed_payees.exists?(match: match_key)
  end

  def mixed_payee_matches=(matches)
    @mixed_payee_matches = matches
  end

  def mixed_payee?
    mixed_payee
  end

  def split? = slices.size > 1
  def draft_slices? = filed_as.nil? && split?
  def split_changed? = draft_slices? && !slices_left_cents.zero?
  def single_category = slices.size == 1 ? slices.first.category : nil

  # Recent charges from this shop a money-in transaction might return.
  def return_candidates
    return self.class.none unless money_in?

    budget.bank_transactions.counted.where.not(id: id).where(amount_cents: ..0)
          .where("counterparty_name = ? OR bank_description = ?", payee, payee)
          .where(occurred_on: 120.days.ago.to_date..Date.current)
          .where(id: TransactionSlice.select(:bank_transaction_id)).newest_first.limit(20)
  end

  # Set by whoever read this inside the database transaction that files it
  # (a batch), so it needn't be read again.
  attr_writer :just_read

  # Files it: into a category, as income or as a transfer. A category filing
  # is one slice. Income, transfer and unfiling collapse any old slices.
  # `income_from`: for income, an IncomeSource or :other.
  def file!(as:, category: nil, income_from: nil, by: nil, via: "person", agent: nil)
    transaction do
      read_again
      self.filed_as = as
      self.filed_by = by
      self.filed_via = via
      self.filed_by_agent = (agent if via == "agent")
      self.filed_at = Time.current
      self.refund_of = nil
      settle_income(as, income_from)
      if as == "category"
        if category.nil? || category.budget_id != budget_id
          errors.add(:base, "Choose a category on this budget")
          raise ActiveRecord::RecordInvalid.new(self)
        end

        self.slices = [ TransactionSlice.new(bank_transaction: self, category: category, amount_cents: amount_cents) ]
      else
        self.slices = []
      end
      save!
      file_payback_payments(category, by: by) if as == "category"
      self
    end
  end

  # Replaces a charge's slices only after the whole set validates. Two or
  # more slices mark the shop mixed; one slice is an ordinary filing. A
  # refund stays linked to its purchase unless `refund_of` says otherwise
  # (nil clears it).
  def split!(slices:, refund_of: self.refund_of, by: nil, via: "person", agent: nil)
    transaction do
      read_again
      if cash?
        errors.add(:base, "Cash stays in one category")
        raise ActiveRecord::RecordInvalid.new(self)
      end
      if refund_of && (refund_of.budget_id != budget_id || refund_of.id == id)
        raise ActiveRecord::RecordInvalid.new(self.tap { _1.errors.add(:refund_of, "must be a charge on this budget") })
      end
      self.filed_as = "category"
      settle_income("category", nil)
      self.filed_by = by
      self.filed_via = via
      self.filed_by_agent = (agent if via == "agent")
      self.filed_at = Time.current
      self.refund_of = refund_of
      self.slices = Array(slices).each_with_index.map do |attributes, position|
        TransactionSlice.new(attributes.to_h.symbolize_keys.except(:id).merge(bank_transaction: self, position: position))
      end
      save!
      MixedPayee.mark!(self, by: by, agent: agent) if split?
      reload
      # One slice is an ordinary filing: linked payments go with it. A
      # split has no one category to offset them against.
      file_payback_payments(single_category, by: by) unless split?
      self
    end
  end

  # Back to the tray. A split's slices stay as a draft so nothing someone
  # cut up is lost, and the editor opens prefilled. One slice is just the
  # category it was filed under, so it goes.
  def unfile!
    transaction do
      read_again
      was_under = single_category
      self.slices = [] unless split?
      self.filed_as = nil
      settle_income(nil, nil)
      self.filed_by = nil
      self.filed_via = nil
      self.filed_by_agent = nil
      self.filed_at = nil
      self.refund_of = nil
      save!
      # Payments that went under that category with this charge wait with it.
      unfile_payback_payments(was_under)
    end
  end

  # What the bank says about it now (MercuryImport, PlaidImport), keeping how
  # someone filed it.
  def update_from_bank!(attributes)
    amount = attributes.fetch(:amount_cents)
    transaction do
      # Someone may have filed it since it was read.
      reload if amount != amount_cents
      if amount != amount_cents && slices.load.any?
        if filed_as == "category" && slices.size == 1 && !(amount * amount_cents).negative?
          # A tip added when a charge posts: it's still the one category.
          slices.first.amount_cents = amount
        else
          # A split can't be shared out again without someone: back to the
          # tray, its parts kept as a draft.
          unfile!
        end
      end
      update!(attributes)
    end
  end

  # The bank's own category in words: Mercury's "Groceries", or Plaid's
  # "FOOD_AND_DRINK_GROCERIES" as "Food and drink groceries".
  def bank_category
    mercury_category&.match?(/\A[A-Z_]+\z/) ? mercury_category.humanize : mercury_category.presence
  end

  # Who filed it, for "Filed under Groceries by …": a person, an agent by
  # its name ("Hermes"), "a rule", or nil.
  def filed_by_name
    case filed_via
    when "rule" then "a rule"
    when "agent" then filed_by_agent.presence || (filed_by ? "#{filed_by.display_name}'s agent" : "an agent")
    else filed_by&.display_name
    end
  end

  # Who typed in cash: the agent's name, or the person.
  def entered_by_name
    entered_by_agent.presence || entered_by&.display_name
  end

  # "Groceries", "Split across 3 categories", "Income", "Transfer", or nil.
  def filing_label
    case filed_as
    when "category"
      split? ? "Split across #{slices.size} categories" : (single_category&.name || "A removed category")
    when "income" then income_name || "Income"
    when "transfer" then "Transfer"
    end
  end

  # "Dylan's paycheck", "Other income", or nil.
  def income_name = other_income? ? "Other income" : income_source&.name

  # Where it's filed as the menus say it: "category-12", "income-5",
  # "income-other", "income", "transfer", or nil.
  def filed_to
    case filed_as
    when "category" then ("category-#{single_category.id}" if single_category)
    when "income" then [ "income", other_income? ? "other" : income_source_id ].compact.join("-")
    else filed_as
    end
  end

  def slices_left_cents = amount_cents - slices.sum(&:amount_cents)

  # What the paybacks on this charge add up to, in magnitudes.
  def paybacks_owed_cents = paybacks.sum(:owed_cents)
  def paybacks_paid_cents = paybacks.sum(:paid_cents)
  def paybacks_still_cents = paybacks_owed_cents - paybacks_paid_cents

  private

  # Preloaded when a caller reads many transactions at once (the API's
  # batch filing), so filing a batch costs one query, not one per row.
  def each_payback(&block)
    records = paybacks.loaded? ? paybacks.to_a : paybacks.includes(:payment_transaction).to_a
    records.each(&block)
  end

  # Linked payback payments still in the tray go under this charge's one
  # category with it, so sorting the charge sorts them too. Payments a
  # person filed by hand already (or a split charge's) stay as they are.
  def file_payback_payments(category, by: nil)
    return if category.nil?

    each_payback do |payback|
      payment = payback.payment_transaction
      next if payment.nil? || payment.filed_as.present? || payment.void?

      payment.file!(as: "category", category: category, by: by)
    end
  end

  # The mirror of file_payback_payments: a payment filed under the
  # category this charge was just taken out of waits in the tray again.
  def unfile_payback_payments(category)
    return if category.nil?

    each_payback do |payback|
      payment = payback.payment_transaction
      next unless payment&.filed_as == "category" && !payment.split? && payment.single_category == category

      payment.unfile!
    end
  end

  # It may have been filed, or its amount changed, since this was loaded (two
  # people, or a person and an agent). Filing replaces the slices it knows of,
  # so one it didn't would stay, and the money count twice. Only one database
  # transaction writes at a time, so what's read here is what's replaced.
  def read_again
    reload unless new_record? || @just_read
  end

  def settle_income(as, from)
    from = nil unless as == "income"
    if from.is_a?(IncomeSource) && from.budget_id != budget_id
      errors.add(:base, "Choose income on this budget")
      raise ActiveRecord::RecordInvalid.new(self)
    end
    self.income_source = (from if from.is_a?(IncomeSource))
    self.other_income = from == :other
  end

  def slices_match_filing
    if cash? && slices.size > 1
      errors.add(:base, "Cash stays in one category")
    elsif filed_as == "category"
      errors.add(:base, "Choose at least one category") if slices.empty?
      errors.add(:base, "A $0 transaction stays in one category") if amount_cents.to_i.zero? && slices.size > 1
      if slices.size > TransactionSlice::MAX_PER_TRANSACTION
        errors.add(:base, "A transaction can have at most #{TransactionSlice::MAX_PER_TRANSACTION} slices")
      end
      left = amount_cents.to_i - slices.sum(&:amount_cents)
      errors.add(:base, "$#{Money.format_plain(left.abs)} left to place") unless left.zero?
    elsif slices.any? && filed_as.present?
      errors.add(:base, "Slices only go with a category filing")
    end
  end

  def refund_is_on_this_budget
    return if refund_of.nil?

    if refund_of.budget_id != budget_id || refund_of.id == id || refund_of.cash? || !refund_of.amount_cents.negative? || !money_in?
      errors.add(:refund_of, "must be a bank charge on this budget")
    end
  end
end
