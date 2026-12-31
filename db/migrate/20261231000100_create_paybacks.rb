class CreatePaybacks < ActiveRecord::Migration[8.1]
  def change
    create_table :paybacks do |t|
      t.references :budget, null: false, foreign_key: { on_delete: :cascade }
      # The charge someone else is paying back (money out, filed under a category).
      t.references :bank_transaction, null: false, foreign_key: { on_delete: :cascade }
      # The money-in transaction that paid it (cash typed in, or a bank
      # payment like a Zelle), when one is linked. One payment, one payback.
      t.references :payment_transaction, foreign_key: { to_table: :bank_transactions, on_delete: :nullify }, index: { unique: true }
      t.string :name, null: false
      t.integer :owed_cents, null: false
      t.integer :paid_cents, null: false, default: 0
      t.string :method # cash, zelle, bank, other; nil while nothing is paid
      t.string :note, limit: 500
      t.timestamps
    end
  end
end
