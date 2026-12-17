# Money in or out of one of the budget's Mercury accounts. `amount_cents`
# keeps Mercury's sign: negative is money going out.
#
# A new one waits in the sorting tray (`filed_as` nil) until someone drags
# it into a category, or marks it income or a transfer between their own
# accounts; a FilingRule (learned from an earlier drag) or someone's agent
# (through the API) can file it first. `filed_via` says which, so the Activity page can show
# it and anyone can change it.
class BankTransaction < ApplicationRecord
  FILED_AS = %w[category income transfer].freeze
  FILED_VIA = %w[person rule agent].freeze
  # Mercury statuses that never moved money: they're kept but not counted.
  VOID = %w[cancelled failed reversed blocked].freeze

  belongs_to :budget
  belongs_to :bank_account
  belongs_to :entered_by, class_name: "User", optional: true # who typed it in (cash)
  belongs_to :category, optional: true
  belongs_to :filed_by, class_name: "User", optional: true

  validates :mercury_id, presence: true, uniqueness: { scope: :budget_id }
  validates :filed_as, inclusion: { in: FILED_AS }, allow_nil: true
  validates :filed_via, inclusion: { in: FILED_VIA }, allow_nil: true
  validate :category_matches_filing

  scope :counted, -> { where.not(status: VOID).where(bank_account_id: BankAccount.counted.select(:id)) }
  scope :unsorted, -> { where(filed_as: nil) }
  scope :filed, -> { where.not(filed_as: nil) }
  scope :newest_first, -> { order(occurred_at: :desc, id: :desc) }
  scope :in_month, ->(month) { where(occurred_on: month.beginning_of_month..month.end_of_month) }
  scope :spending, -> { where(filed_as: "category") }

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
  # "••4821" or store numbers that change from one charge to the next.
  def self.match_key(name)
    name.to_s.downcase.gsub(/[•*#]+\s*\d+/, " ").gsub(/\d{3,}/, " ").squish.first(120)
  end

  def match_key
    self.class.match_key(payee)
  end

  # Files it: into a category, or as income or a transfer. `by` is the
  # person who did it, if a person did (or whose agent did); `agent` the
  # agent's name, when it came through the API.
  def file!(as:, category: nil, by: nil, via: "person", agent: nil)
    update!(filed_as: as, category: (category if as == "category"), filed_by: by, filed_via: via,
            filed_by_agent: (agent if via == "agent"), filed_at: Time.current)
  end

  # Back to the tray.
  def unfile!
    update!(filed_as: nil, category: nil, filed_by: nil, filed_via: nil, filed_by_agent: nil, filed_at: nil)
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

  # "Groceries", "Income", "Transfer", or nil while unsorted.
  def filing_label
    case filed_as
    when "category" then category&.name || "A removed category"
    when "income" then "Income"
    when "transfer" then "Transfer"
    end
  end

  private

  def category_matches_filing
    if filed_as == "category"
      errors.add(:category, "must be chosen") unless category
      errors.add(:category, "must be on this budget") if category && category.budget_id != budget_id
    elsif category_id
      errors.add(:category, "only goes with a category filing")
    end
  end
end
