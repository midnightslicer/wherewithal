# The built-in assistant goes: people bring their own agent instead, through
# the API (Api::V1) with a key made on the Agents page (ApiKey). What the
# assistant filed keeps saying so, as filed by an agent.
class ReplaceAssistantWithApiKeys < ActiveRecord::Migration[8.1]
  def up
    drop_table :assistant_messages
    remove_column :budgets, :assistant_base_url
    remove_column :budgets, :assistant_api_key
    remove_column :budgets, :assistant_model
    remove_column :budgets, :assistant_enabled
    remove_column :budgets, :assistant_sorts_new
    execute "UPDATE bank_transactions SET filed_via = 'agent' WHERE filed_via = 'assistant'"

    # One key reaches one budget, as one person on it. Only a digest of the
    # key is kept; the key itself is shown once, when it's made.
    create_table :api_keys do |t|
      t.references :budget, null: false, foreign_key: true
      t.references :user, null: false, foreign_key: true
      t.string :name, null: false
      t.string :token_digest, null: false, index: { unique: true }
      t.string :last_four, null: false
      t.boolean :can_change, null: false, default: true
      t.datetime :last_used_at
      t.timestamps
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
