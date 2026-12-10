# Hearth Auth 0.2: emailed sign-in links and codes, and links an admin hands over.
class AddHearthAuthSignInLinks < ActiveRecord::Migration[8.1]
  def change
    create_table :sign_in_links do |t|
      t.references :user, null: false, foreign_key: true
      t.string :token_digest, null: false
      t.string :code_digest
      t.integer :code_attempts, null: false, default: 0
      t.datetime :expires_at, null: false
      t.timestamps
    end
    add_index :sign_in_links, :token_digest, unique: true
  end
end
