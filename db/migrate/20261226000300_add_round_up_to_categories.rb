# A percent category's share can be rounded up to the next $5.
class AddRoundUpToCategories < ActiveRecord::Migration[8.1]
  def change
    add_column :categories, :round_up, :boolean, default: false, null: false
  end
end
