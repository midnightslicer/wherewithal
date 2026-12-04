# A notification that must go out once only ("Groceries is over the plan
# for March"). Claiming is the insert: only the caller whose insert
# succeeds sends it.
class AlertSent < ApplicationRecord
  self.table_name = "alerts_sent"

  belongs_to :budget

  def self.claim(budget, key)
    insert!({ budget_id: budget.id, key: key, created_at: Time.current })
    true
  rescue ActiveRecord::RecordNotUnique
    false
  end
end
