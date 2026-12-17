# What an agent does says which agent did it, by its key's name ("Filed
# under Groceries by Hermes"). Kept as text, so it still reads right after
# the key is turned off.
class AddAgentNames < ActiveRecord::Migration[8.1]
  def change
    add_column :bank_transactions, :filed_by_agent, :string
    add_column :bank_transactions, :entered_by_agent, :string
    add_column :filing_rules, :created_by_agent, :string
  end
end
