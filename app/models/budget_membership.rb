class BudgetMembership < ApplicationRecord
  include RefreshesBudget

  belongs_to :user
  belongs_to :budget

  validates :user_id, uniqueness: { scope: :budget_id }

  # Leaving a budget (or being taken off it) turns off your agents' keys to it.
  after_destroy_commit { ApiKey.where(budget_id: budget_id, user_id: user_id).delete_all }
  # And their open pages stop hearing it at once.
  after_destroy_commit { user&.close_live_connections }
end
