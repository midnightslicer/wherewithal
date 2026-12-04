class BudgetMembership < ApplicationRecord
  belongs_to :user
  belongs_to :budget

  validates :user_id, uniqueness: { scope: :budget_id }
end
