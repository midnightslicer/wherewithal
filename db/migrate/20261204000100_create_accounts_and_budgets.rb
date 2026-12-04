# People, sign-in, budgets (the family noun: everyone on one budget shares
# its bank accounts and plan), invitations, settings and notifications.
# Ported from Whereabouts, where a budget was a household.
class CreateAccountsAndBudgets < ActiveRecord::Migration[8.1]
  def change
    create_table :users do |t|
      t.string :email, null: false, default: ""
      t.string :encrypted_password, null: false, default: ""
      t.string :reset_password_token
      t.datetime :reset_password_sent_at
      t.datetime :remember_created_at
      t.string :remember_token
      t.string :display_name
      t.string :color, null: false, default: "#6366f1"
      t.boolean :admin, null: false, default: false
      t.text :otp_secret
      t.datetime :otp_enabled_at
      t.integer :otp_last_used_step
      t.text :otp_recovery_codes
      t.string :webauthn_id
      t.string :session_token
      t.integer :quiet_hours_start
      t.integer :quiet_hours_end
      t.datetime :notifications_paused_until
      t.string :last_seen_version
      t.timestamps
    end
    add_index :users, :email, unique: true
    add_index :users, :reset_password_token, unique: true
    add_index :users, :webauthn_id, unique: true
    add_index :users, :admin

    create_table :passkeys do |t|
      t.references :user, null: false, foreign_key: true
      t.string :external_id, null: false
      t.binary :public_key, null: false
      t.integer :algorithm, null: false
      t.integer :sign_count, null: false, default: 0
      t.string :transports
      t.boolean :backed_up, null: false, default: false
      t.string :name, null: false
      t.datetime :last_used_at
      t.timestamps
    end
    add_index :passkeys, :external_id, unique: true

    create_table :budgets do |t|
      t.string :name, null: false
      t.string :time_zone
      # Bank refreshes (BankRefresh): the last one that finished, one being
      # run now, and whether this round's one early refresh is still unused.
      t.datetime :synced_at
      t.datetime :sync_started_at
      t.boolean :manual_refresh_available, null: false, default: true
      t.string :sync_error
      # The budget's own assistant (Assistant): any OpenAI-compatible
      # provider its members choose, with their own key (encrypted). It
      # reads and changes this budget only while it's turned on.
      t.string :assistant_base_url
      t.text :assistant_api_key
      t.string :assistant_model
      t.boolean :assistant_enabled, null: false, default: false
      t.boolean :assistant_sorts_new, null: false, default: false
      t.timestamps
    end

    create_table :budget_memberships do |t|
      t.references :user, null: false, foreign_key: true
      t.references :budget, null: false, foreign_key: true
      t.timestamps
    end
    add_index :budget_memberships, [ :user_id, :budget_id ], unique: true

    create_table :invitations do |t|
      # Nil: they make a budget of their own when they join.
      t.references :budget, foreign_key: true
      t.references :invited_by, foreign_key: { to_table: :users }
      t.string :email
      t.string :note
      t.string :token, null: false
      t.datetime :expires_at, null: false
      t.datetime :accepted_at
      t.timestamps
    end
    add_index :invitations, :token, unique: true
    add_index :invitations, :email

    create_table :settings do |t|
      t.string :key, null: false
      t.text :value
      t.timestamps
    end
    add_index :settings, :key, unique: true

    create_table :push_subscriptions do |t|
      t.references :user, null: false, foreign_key: true
      t.text :endpoint, null: false
      t.text :p256dh, null: false
      t.text :auth, null: false
      t.string :user_agent
      t.datetime :last_used_at
      t.string :last_error
      t.datetime :failed_at
      t.timestamps
    end
    add_index :push_subscriptions, :endpoint, unique: true

    create_table :notification_preferences do |t|
      t.references :user, null: false, foreign_key: true, index: false
      t.string :category, null: false
      t.boolean :push, null: false
      t.boolean :email, null: false
      t.timestamps
    end
    add_index :notification_preferences, [ :user_id, :category ], unique: true

    # Notifications that must only ever go out once (a category going over
    # its plan in a month): the insert is the claim (AlertSent.claim).
    create_table :alerts_sent do |t|
      t.references :budget, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :key, null: false
      t.datetime :created_at, null: false
    end
    add_index :alerts_sent, [ :budget_id, :key ], unique: true
  end
end
