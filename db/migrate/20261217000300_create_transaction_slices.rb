# On SQLite, removing or adding a foreign key column rebuilds the table:
# Rails copies it, drops the original and renames the copy. Dropping
# bank_transactions inside the migration's transaction fires ON DELETE
# CASCADE on anything pointing at it, so transaction_slices only gets its
# foreign key to bank_transactions once bank_transactions has been rebuilt
# for the last time. Otherwise every copied filing would be deleted.
class CreateTransactionSlices < ActiveRecord::Migration[8.1]
  def up
    create_table :transaction_slices do |t|
      t.references :bank_transaction, null: false, foreign_key: false, index: true
      t.references :category, null: false, foreign_key: { on_delete: :restrict }, index: true
      t.integer :amount_cents, null: false
      t.string :note, limit: 500
      t.text :items, default: "[]", null: false
      t.integer :position, default: 0, null: false
      t.timestamps
    end
    add_index :transaction_slices, [ :bank_transaction_id, :position ]

    create_table :mixed_payees do |t|
      t.references :budget, null: false, foreign_key: { on_delete: :cascade }
      t.string :match, null: false
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :created_by_agent
      t.timestamps
    end
    add_index :mixed_payees, [ :budget_id, :match ], unique: true

    execute <<~SQL
      INSERT INTO transaction_slices (bank_transaction_id, category_id, amount_cents, position, created_at, updated_at)
      SELECT id, category_id, amount_cents, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
      FROM bank_transactions WHERE category_id IS NOT NULL AND filed_as = 'category'
    SQL

    # Filed under a category that's gone (its foreign key was nullified):
    # nothing says where it went, so it waits in the tray to be sorted again.
    execute <<~SQL
      UPDATE bank_transactions
      SET filed_as = NULL, filed_by_id = NULL, filed_via = NULL, filed_by_agent = NULL, filed_at = NULL
      WHERE filed_as = 'category' AND category_id IS NULL
    SQL

    remove_foreign_key :bank_transactions, :categories
    remove_column :bank_transactions, :category_id
    add_reference :bank_transactions, :refund_of, foreign_key: { to_table: :bank_transactions }

    # Last: this rebuilds transaction_slices, which nothing points at.
    add_foreign_key :transaction_slices, :bank_transactions, on_delete: :cascade
  end

  def down
    # Take the foreign key off first, for the same reason as in up.
    remove_foreign_key :transaction_slices, :bank_transactions
    remove_reference :bank_transactions, :refund_of, foreign_key: { to_table: :bank_transactions }
    add_column :bank_transactions, :category_id, :integer
    execute <<~SQL
      UPDATE bank_transactions SET category_id = (
        SELECT category_id FROM transaction_slices
        WHERE transaction_slices.bank_transaction_id = bank_transactions.id
        ORDER BY position, id LIMIT 1
      )
      WHERE filed_as = 'category'
    SQL
    drop_table :mixed_payees
    drop_table :transaction_slices
    add_index :bank_transactions, :category_id
    add_foreign_key :bank_transactions, :categories, on_delete: :nullify
  end
end
