class RemoveSyncErrorFromBudgets < ActiveRecord::Migration[8.1]
  def change
    remove_column :budgets, :sync_error, :string
  end
end
