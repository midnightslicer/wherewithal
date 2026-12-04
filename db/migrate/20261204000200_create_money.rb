# The money: Mercury connections and the accounts and transactions they
# bring in, and the plan (income, categories) transactions are filed into.
# Every amount is integer cents.
class CreateMoney < ActiveRecord::Migration[8.1]
  def change
    # One Mercury API token (personal or business). A budget can have
    # several, so one budget can see both.
    create_table :mercury_connections do |t|
      t.references :budget, null: false, foreign_key: true
      t.references :added_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :name, null: false
      t.text :api_token # nil after a restore onto other keys: added again on the Banks page
      t.string :environment, null: false, default: "production"
      t.string :organization_kind
      t.string :organization_name
      t.datetime :synced_at
      t.string :last_error
      t.datetime :failed_at
      t.timestamps
    end

    create_table :bank_accounts do |t|
      t.references :budget, null: false, foreign_key: true
      t.references :mercury_connection, null: false, foreign_key: true
      t.string :mercury_id, null: false
      t.string :name, null: false
      t.string :nickname
      t.string :kind
      # deposit (checking, savings) or credit (Mercury IO card).
      t.string :account_type, null: false, default: "deposit"
      t.string :status
      t.string :last_four
      t.integer :current_balance_cents
      t.integer :available_balance_cents
      # Left out, its transactions never reach the sorting tray or totals.
      t.boolean :included, null: false, default: true
      t.timestamps
    end
    add_index :bank_accounts, [ :mercury_connection_id, :mercury_id ], unique: true

    create_table :categories do |t|
      t.references :budget, null: false, foreign_key: true
      t.string :name, null: false
      # Must pay: the bills that come first (electric, internet, rent).
      t.boolean :essential, null: false, default: false
      # amount: the same dollars every month; percent: a share of income.
      t.string :plan_type, null: false, default: "amount"
      t.integer :amount_cents, null: false, default: 0
      t.integer :percent_bps, null: false, default: 0 # 1000 = 10%
      t.integer :position, null: false, default: 0
      t.datetime :archived_at
      t.timestamps
    end
    add_index :categories, [ :budget_id, :position ]

    create_table :income_sources do |t|
      t.references :budget, null: false, foreign_key: true
      t.string :name, null: false
      t.integer :amount_cents, null: false
      t.string :frequency, null: false, default: "monthly"
      t.integer :position, null: false, default: 0
      t.timestamps
    end

    create_table :bank_transactions do |t|
      t.references :budget, null: false, foreign_key: true, index: false
      t.references :bank_account, null: false, foreign_key: true
      t.string :mercury_id, null: false
      # Mercury's sign: negative is money going out.
      t.integer :amount_cents, null: false
      t.string :status, null: false
      t.string :kind
      t.string :counterparty_name
      t.string :bank_description
      t.string :note
      t.string :mercury_category
      t.datetime :occurred_at, null: false
      t.date :occurred_on, null: false
      t.datetime :posted_at
      # How it counts: nil while it waits in the tray; category, income or
      # transfer (money moving between your own accounts: not spending).
      t.string :filed_as
      t.references :category, foreign_key: { on_delete: :nullify }
      t.references :filed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :filed_via # person, rule, assistant
      t.datetime :filed_at
      t.timestamps
    end
    add_index :bank_transactions, [ :budget_id, :mercury_id ], unique: true
    add_index :bank_transactions, [ :budget_id, :filed_as, :occurred_on ]
    add_index :bank_transactions, [ :budget_id, :occurred_on ]

    # "Always file <payee> under <category>": learned from a drag.
    create_table :filing_rules do |t|
      t.references :budget, null: false, foreign_key: true, index: false
      t.string :match, null: false
      t.string :filed_as, null: false
      t.references :category, foreign_key: { on_delete: :cascade }
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
    add_index :filing_rules, [ :budget_id, :match ], unique: true

    # The assistant's conversations, one thread per person per budget.
    create_table :assistant_messages do |t|
      t.references :budget, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true, index: false
      t.string :role, null: false # user, assistant
      t.json :content, null: false
      t.timestamps
    end
    add_index :assistant_messages, [ :budget_id, :user_id, :id ]
  end
end
