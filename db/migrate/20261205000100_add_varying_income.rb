# Income that varies (contracting, freelancing, commission): a source can
# plan on a month you can count on or on what came in the month before, and
# any one month's income can be set by hand (MonthIncome).
class AddVaryingIncome < ActiveRecord::Migration[8.1]
  def change
    add_column :income_sources, :plans_on, :string, null: false, default: "amount"

    create_table :month_incomes do |t|
      t.references :budget, null: false, foreign_key: true
      t.date :month, null: false
      t.integer :amount_cents, null: false
      t.timestamps
    end
    add_index :month_incomes, [ :budget_id, :month ], unique: true
  end
end
