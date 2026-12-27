# "File everything from <payee> under <category>": learned when someone
# drags a transaction and leaves "Do this every time" ticked. New
# transactions from the same payee are filed by it on arrival
# (MercuryImport, PlaidImport), marked "by rule" so anyone can see and change it.
class FilingRule < ApplicationRecord
  include RefreshesBudget

  belongs_to :budget
  belongs_to :category, optional: true
  belongs_to :income_source, optional: true
  belongs_to :created_by, class_name: "User", optional: true

  validates :match, presence: true, uniqueness: { scope: :budget_id }
  validates :filed_as, inclusion: { in: BankTransaction::FILED_AS }
  validate { errors.add(:category, "must be chosen") if filed_as == "category" && category.nil? }

  # Remembers (or changes) where this payee's transactions go. `agent`:
  # the agent's name, when it came through the API.
  def self.learn(transaction, by:, agent: nil)
    return if transaction.mixed_payee?

    rule = transaction.budget.filing_rules.find_or_initialize_by(match: transaction.match_key)
    rule.update!(filed_as: transaction.filed_as, category: transaction.single_category,
                 income_source: transaction.income_source, other_income: transaction.other_income, created_by: by, created_by_agent: agent)
    rule
  end

  # Who made it: an agent by its name, the person, or nil if they've left.
  def made_by_name
    created_by_agent.presence || created_by&.display_name
  end

  # Files whichever unsorted transactions a rule matches. Returns how many.
  def self.apply(budget, transactions)
    rules = budget.filing_rules.includes(:category, :income_source).index_by(&:match)
    mixed = budget.mixed_payees.pluck(:match)
    return 0 if rules.empty? || (rules.keys & mixed).size == rules.size

    timeline = budget.timeline
    transactions.count do |transaction|
      rule = rules[transaction.match_key]
      next false unless rule && !transaction.sorted? && !mixed.include?(transaction.match_key)
      # Taken off the plan: the rule waits in case it comes back.
      place = rule.category || rule.income_source
      next false if place && !timeline.on?(place, transaction.occurred_on)

      BankTransaction.transaction do
        next false if transaction.reload.sorted? # someone just filed it: theirs stands

        transaction.file!(as: rule.filed_as, category: rule.category, income_from: rule.income_from, by: nil, via: "rule")
        true
      end
    end
  end

  def label
    case filed_as
    when "category" then category&.name
    when "income" then other_income? ? "Other income" : income_source&.name || "Income"
    else filed_as.capitalize
    end
  end

  # As BankTransaction#file! takes it.
  def income_from = other_income? ? :other : income_source
end
