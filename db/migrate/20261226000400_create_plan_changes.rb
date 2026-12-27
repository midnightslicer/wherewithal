# What a category or an income source is planned at moves out of its row and
# into dated changes (PlanChange), so a change in December leaves November
# as it was. What's here now is taken to have been so since the budget's
# first transaction.
#
# The old columns go with SQLite's own DROP COLUMN: remove_column rebuilds
# the table, which would trip the foreign keys pointing at it (AGENTS.md).
class CreatePlanChanges < ActiveRecord::Migration[8.1]
  CATEGORY = %w[essential plan_type amount_cents percent_bps round_up every_months due_on set_aside_cents carry_over carries_from].freeze
  INCOME = %w[amount_cents frequency plans_on].freeze
  YES_NO = %w[essential round_up carry_over].freeze

  def up
    create_table :plan_changes do |t|
      t.references :budget, null: false, foreign_key: { on_delete: :cascade }
      t.string :item_type, null: false
      t.integer :item_id, null: false
      t.date :month, null: false
      t.boolean :only_month, null: false, default: false
      t.boolean :off, null: false, default: false
      t.json :settings, null: false, default: {}
      t.timestamps
      t.index %i[item_type item_id month only_month], unique: true, name: "index_plan_changes_on_item_and_month"
    end

    # A name is one category's now, in the plan or not.
    execute <<~SQL
      UPDATE categories SET name = SUBSTR(name, 1, 40) || ' (removed ' || id || ')'
      WHERE archived_at IS NOT NULL AND EXISTS (
        SELECT 1 FROM categories other WHERE other.budget_id = categories.budget_id AND other.id <> categories.id
          AND LOWER(other.name) = LOWER(categories.name))
    SQL
    copy "categories", "Category", CATEGORY
    copy "income_sources", "IncomeSource", INCOME
    execute <<~SQL
      INSERT INTO plan_changes (budget_id, item_type, item_id, month, only_month, off, settings, created_at, updated_at)
      SELECT c.budget_id, 'Category', c.id, strftime('%Y-%m-01', c.archived_at), 0, 1, p.settings, c.archived_at, c.archived_at
      FROM categories c JOIN plan_changes p ON p.item_type = 'Category' AND p.item_id = c.id
      WHERE c.archived_at IS NOT NULL
      ON CONFLICT (item_type, item_id, month, only_month) DO UPDATE SET off = 1
    SQL

    (CATEGORY + %w[archived_at]).each { |column| execute "ALTER TABLE categories DROP COLUMN #{column}" }
    INCOME.each { |column| execute "ALTER TABLE income_sources DROP COLUMN #{column}" }
  end

  def down = raise(ActiveRecord::IrreversibleMigration)

  private

  def copy(table, type, columns)
    settings = columns.map { |column| "'#{column}', #{YES_NO.include?(column) ? "json(IIF(#{column}, 'true', 'false'))" : column}" }.join(", ")
    execute <<~SQL
      INSERT INTO plan_changes (budget_id, item_type, item_id, month, only_month, off, settings, created_at, updated_at)
      SELECT budget_id, '#{type}', id,
             MIN(strftime('%Y-%m-01', created_at),
                 COALESCE((SELECT strftime('%Y-%m-01', MIN(occurred_on)) FROM bank_transactions t WHERE t.budget_id = #{table}.budget_id), '9999')),
             0, 0, json_object(#{settings}), created_at, updated_at
      FROM #{table}
    SQL
  end
end
