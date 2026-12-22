require "test_helper"
require Rails.root.join("db/migrate/20261217000300_create_transaction_slices")

# The migration runs against real rows in its own SQLite file, inside a
# transaction as db:migrate runs it. SQLite rebuilds a table to drop a
# column, and a cascading foreign key on that table once deleted every
# slice the migration had just copied.
class CreateTransactionSlicesMigrationTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  class Scratch < ActiveRecord::Base
    self.abstract_class = true
  end

  setup do
    @dir = Dir.mktmpdir
    Scratch.establish_connection(adapter: "sqlite3", database: File.join(@dir, "migration.sqlite3"))
    @db = Scratch.lease_connection
    load_current_schema
    @migration = CreateTransactionSlices.new
    @migration.verbose = false
    migrate(:down) # back to the schema before slices
  end

  teardown do
    Scratch.remove_connection
    FileUtils.rm_rf(@dir)
  end

  test "every category filing becomes one slice, and back again" do
    seed
    migrate(:up)
    assert_equal [ [ 1, 1, -500 ], [ 2, 1, -700 ] ],
                 @db.select_rows("SELECT bank_transaction_id, category_id, amount_cents FROM transaction_slices ORDER BY bank_transaction_id")
    assert_includes @db.foreign_keys(:transaction_slices).map(&:to_table), "bank_transactions"

    # Filed under a category that's gone: back to the tray, not left without a part.
    assert_equal [ [ 4, nil, nil, nil ] ],
                 @db.select_rows("SELECT id, filed_as, filed_via, filed_at FROM bank_transactions WHERE id = 4")
    assert_equal [ "income" ], @db.select_values("SELECT filed_as FROM bank_transactions WHERE id = 3")

    migrate(:down)
    assert_equal [ [ 1, 1 ], [ 2, 1 ], [ 3, nil ], [ 4, nil ] ], @db.select_rows("SELECT id, category_id FROM bank_transactions ORDER BY id")
  end

  private

  def migrate(direction)
    @db.transaction { @migration.exec_migration(@db, direction) }
  end

  def load_current_schema
    body = File.read(Rails.root.join("db/schema.rb"))[/define\(version: [\d_]+\) do\n(.*)\nend/m, 1]
    schema = ActiveRecord::Schema[8.1].new
    schema.verbose = false
    schema.instance_variable_set(:@connection, @db)
    schema.instance_eval(body)
  end

  def seed
    @db.execute(<<~SQL)
      INSERT INTO budgets (id, name, created_at, updated_at) VALUES (1, 'b', datetime(), datetime())
    SQL
    @db.execute(<<~SQL)
      INSERT INTO bank_accounts (id, budget_id, mercury_id, name, account_type, included, created_at, updated_at)
      VALUES (1, 1, 'a', 'Checking', 'checking', 1, datetime(), datetime())
    SQL
    @db.execute(<<~SQL)
      INSERT INTO categories (id, budget_id, name, essential, plan_type, amount_cents, percent_bps, position,
                              set_aside_cents, carry_over, created_at, updated_at)
      VALUES (1, 1, 'Groceries', 0, 'fixed', 0, 0, 0, 0, 0, datetime(), datetime())
    SQL
    @db.execute(<<~SQL)
      INSERT INTO bank_transactions (id, budget_id, bank_account_id, mercury_id, amount_cents, status,
                                     occurred_at, occurred_on, filed_as, category_id, created_at, updated_at)
      VALUES (1, 1, 1, 't1', -500, 'sent', datetime(), date(), 'category', 1, datetime(), datetime()),
             (2, 1, 1, 't2', -700, 'sent', datetime(), date(), 'category', 1, datetime(), datetime()),
             (3, 1, 1, 't3', 900, 'sent', datetime(), date(), 'income', NULL, datetime(), datetime()),
             (4, 1, 1, 't4', -300, 'sent', datetime(), date(), 'category', NULL, datetime(), datetime())
    SQL
  end
end
