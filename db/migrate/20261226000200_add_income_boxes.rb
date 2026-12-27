# Which income something filed as Income came from: one of the budget's
# income sources, or "other" (a gift). Neither is what was filed before
# there was a choice: it counts as part of the usual pay, as it always has.
#
# Plain columns, no foreign keys: adding one rebuilds the table on SQLite,
# and dropping the old bank_transactions deletes every slice (see
# CreateTransactionSlices). IncomeSource looks after them when it goes.
class AddIncomeBoxes < ActiveRecord::Migration[8.1]
  def change
    %i[bank_transactions filing_rules].each do |table|
      add_column table, :income_source_id, :integer
      add_column table, :other_income, :boolean, default: false, null: false
      add_index table, :income_source_id
    end
  end
end
