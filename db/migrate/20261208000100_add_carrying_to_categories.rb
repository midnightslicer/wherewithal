# Money that carries from month to month: bills every few months (saved for
# a little each month, plan_type "bill") and categories that carry over
# what's left. `carries_from` is the month the balance starts from; a bill
# can start with money already set aside.
class AddCarryingToCategories < ActiveRecord::Migration[8.1]
  def change
    add_column :categories, :every_months, :integer
    add_column :categories, :due_on, :date
    add_column :categories, :set_aside_cents, :integer, null: false, default: 0
    add_column :categories, :carry_over, :boolean, null: false, default: false
    add_column :categories, :carries_from, :date
  end
end
