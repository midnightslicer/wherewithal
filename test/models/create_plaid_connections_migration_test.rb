require "test_helper"
require Rails.root.join("db/migrate/20261224000100_create_plaid_connections")

# Adding a foreign key rebuilds bank_accounts on SQLite: every account,
# transaction and slice already here must come through it (AGENTS.md).
class CreatePlaidConnectionsMigrationTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  class Scratch < ActiveRecord::Base
    self.abstract_class = true
  end

  setup do
    @dir = Dir.mktmpdir
    Scratch.establish_connection(adapter: "sqlite3", database: File.join(@dir, "migration.sqlite3"))
    @db = Scratch.lease_connection
    schema = ActiveRecord::Schema[8.1].new
    schema.verbose = false
    schema.instance_variable_set(:@connection, @db)
    schema.instance_eval(File.read(Rails.root.join("db/schema.rb"))[/define\(version: [\d_]+\) do\n(.*)\nend/m, 1])
    @migration = CreatePlaidConnections.new
    @migration.verbose = false
    migrate(:down)
  end

  teardown do
    Scratch.remove_connection
    FileUtils.rm_rf(@dir)
  end

  test "accounts, transactions and slices all survive, there and back" do
    seed
    before = everything
    assert_equal [ 2, 2, 1 ], before.map(&:size)
    migrate(:up)
    assert_equal before, everything
    assert_includes @db.foreign_keys(:bank_accounts).map(&:to_table), "plaid_connections"
    assert_includes @db.foreign_keys(:bank_transactions).map(&:to_table), "bank_accounts"
    assert_empty @db.select_rows("PRAGMA foreign_key_check")
    migrate(:down)
    assert_equal before, everything
  end

  private

  def migrate(direction)
    @db.transaction { @migration.exec_migration(@db, direction) }
  end

  def everything
    [ "SELECT id, budget_id, mercury_connection_id, mercury_id, name, included FROM bank_accounts",
      "SELECT id, bank_account_id, mercury_id, amount_cents, filed_as FROM bank_transactions",
      "SELECT id, bank_transaction_id, category_id, amount_cents, note FROM transaction_slices" ].map { @db.select_rows("#{_1} ORDER BY id") }
  end

  def seed
    now = "datetime(), datetime()"
    @db.execute("INSERT INTO budgets (id, name, created_at, updated_at) VALUES (1, 'b', #{now})")
    @db.execute("INSERT INTO mercury_connections (id, budget_id, name, created_at, updated_at) VALUES (1, 1, 'Personal', #{now})")
    @db.execute("INSERT INTO bank_accounts (id, budget_id, mercury_connection_id, mercury_id, name, included, created_at, updated_at) " \
                "VALUES (1, 1, 1, 'a', 'Checking', 1, #{now}), (2, 1, NULL, 'cash', 'Cash', 1, #{now})")
    @db.execute("INSERT INTO categories (id, budget_id, name, created_at, updated_at) VALUES (1, 1, 'Groceries', #{now})")
    @db.execute("INSERT INTO bank_transactions (id, budget_id, bank_account_id, mercury_id, amount_cents, status, occurred_at, occurred_on, filed_as, created_at, updated_at) " \
                "VALUES (1, 1, 1, 't1', -500, 'sent', datetime(), date(), 'category', #{now}), (2, 1, 2, 'cash-1', -700, 'sent', datetime(), date(), NULL, #{now})")
    @db.execute("INSERT INTO transaction_slices (id, bank_transaction_id, category_id, amount_cents, note, created_at, updated_at) VALUES (1, 1, 1, -500, 'Food', #{now})")
  end
end
