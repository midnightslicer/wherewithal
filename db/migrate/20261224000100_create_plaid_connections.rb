# Banks other than Mercury, connected through Plaid. A Plaid account uses
# bank_accounts.mercury_id for Plaid's account id, and its transactions use
# bank_transactions.mercury_id for Plaid's transaction id, as cash already
# does with ids of its own: renaming those columns would rebuild
# bank_transactions, and dropping that takes every slice with it (AGENTS.md).
#
# Adding the foreign key does rebuild bank_accounts. Nothing cascades from
# it, so no transaction goes; CreatePlaidConnectionsMigrationTest checks.
class CreatePlaidConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :plaid_connections do |t|
      t.references :budget, null: false, foreign_key: true
      t.references :added_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :name, null: false
      t.string :institution_id
      t.string :institution_name
      t.string :item_id, null: false
      t.text :access_token # nil once Plaid forgets the item, or after a restore onto other keys
      t.text :sync_cursor # how far /transactions/sync has been read and saved
      t.boolean :needs_sign_in, null: false, default: false
      t.datetime :synced_at
      t.string :last_error
      t.datetime :failed_at
      t.timestamps
    end
    add_index :plaid_connections, :item_id, unique: true

    add_reference :bank_accounts, :plaid_connection, foreign_key: true, index: false
    add_index :bank_accounts, [ :plaid_connection_id, :mercury_id ], unique: true
  end
end
