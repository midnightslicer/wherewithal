# A shop that sells everything: never guess a category or learn a rule for
# it again until someone forgets the marker on the Rules page.
class MixedPayee < ApplicationRecord
  include RefreshesBudget

  belongs_to :budget
  belongs_to :created_by, class_name: "User", optional: true

  validates :match, presence: true, uniqueness: { scope: :budget_id }

  def self.mark!(transaction, by: nil, agent: nil)
    transaction.budget.transaction do
      marker = transaction.budget.mixed_payees.find_or_initialize_by(match: transaction.match_key)
      marker.update!(created_by: by, created_by_agent: agent)
      transaction.budget.filing_rules.where(match: transaction.match_key).delete_all
      marker
    end
  end

  def self.mixed?(budget, transaction)
    budget.mixed_payees.exists?(match: transaction.match_key)
  end

  def forget!
    destroy!
  end

  def made_by_name
    created_by_agent.presence || created_by&.display_name
  end
end
