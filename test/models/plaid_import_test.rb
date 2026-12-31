require "test_helper"

class PlaidImportTest < ActiveSupport::TestCase
  setup do
    FakePlaid.configure!
    @budget = budgets(:smiths)
    @connection = @budget.plaid_connections.create!(name: "New bank", item_id: "item-1", access_token: "access-sandbox-secret", added_by: users(:admin))
  end

  test "reads the bank, its accounts and transactions, with Plaid's signs turned round" do
    fake = import(sync(added: [ row("t-1", 89.4, name: "Kroger"), row("t-2", -4.35, name: "Refund Shop"), row("t-3", 0.29, account: "card") ]))
    assert @import.ok?, @import.error
    assert_equal 3, @import.new_count

    assert_equal "First Platypus Bank", @connection.reload.label
    assert_equal "cursor-1", @connection.sync_cursor
    checking, card = %w[chk card].map { |id| @connection.bank_accounts.find_by!(mercury_id: id) }
    assert_equal [ "deposit", "0000", 11_010, 10_007 ], checking.then { [ _1.account_type, _1.last_four, _1.current_balance_cents, _1.available_balance_cents ] }
    assert_equal [ "credit", -41_029, nil ], card.then { [ _1.account_type, _1.current_balance_cents, _1.available_balance_cents ] }

    kroger = found("t-1")
    assert_equal [ -8940, "Kroger", "KROGER 123", "sent", Date.current ],
                 [ kroger.amount_cents, kroger.payee, kroger.bank_description, kroger.status, kroger.occurred_on ]
    assert_equal "General merchandise other", kroger.bank_category
    assert_equal [ 435, -29 ], [ found("t-2").amount_cents, found("t-3").amount_cents ]

    path, _body, request, uri = fake.requests.first
    assert_equal [ "/item/get", "sandbox.plaid.com", "client-id", "plaid-server-secret" ],
                 [ path, uri.host, request["PLAID-CLIENT-ID"], request["PLAID-SECRET"] ]
    assert_not fake.asked("/transactions/sync").first.key?("cursor")
  end

  test "every cent survives the trip from dollars" do
    amounts = [ 0.01, 0.07, 1.1, 2.3, 4.35, 8.2, 16.4, 19.99, 1.005e2, 1234.56, 99999.99 ]
    import(sync(added: amounts.each_with_index.map { |amount, n| row("t-#{n}", amount) }))
    assert_equal amounts.map { -(BigDecimal(_1.to_s) * 100).to_i }, amounts.each_index.map { found("t-#{_1}").amount_cents }
  end

  test "a card the bank owes money on has a balance the other way" do
    accounts = FakePlaid::BANK["/accounts/get"].deep_dup
    accounts["accounts"][1]["balances"]["current"] = -12.5
    import(sync, "/accounts/get" => accounts)
    assert_equal 1250, @connection.bank_accounts.find_by!(mercury_id: "card").current_balance_cents
  end

  test "loans, investments and other currencies aren't read" do
    accounts = FakePlaid::BANK["/accounts/get"].deep_dup
    accounts["accounts"] << { "account_id" => "loan", "name" => "Mortgage", "type" => "loan", "balances" => { "current" => 9, "iso_currency_code" => "USD" } }
    accounts["accounts"] << { "account_id" => "cad", "name" => "Canada", "type" => "depository", "balances" => { "current" => 9, "iso_currency_code" => "CAD" } }
    import(sync(added: [ row("l", 5, account: "loan"), row("c", 5, account: "cad"), row("e", 5, iso_currency_code: "EUR"), row("ok", 5) ]), "/accounts/get" => accounts)
    assert_equal %w[card chk], @connection.bank_accounts.pluck(:mercury_id).sort
    assert_equal [ "ok" ], @import.new_transactions.map(&:mercury_id)
  end

  test "reads on from the saved cursor, page by page, and changes what changed" do
    import(sync(added: [ row("t-1", 10), row("t-2", 20) ]))
    found("t-1").file!(as: "category", category: categories(:groceries), by: users(:admin))
    fake = import([ sync(modified: [ row("t-1", 12.5) ], cursor: "page-2", has_more: true), sync(added: [ row("t-3", 1) ], removed: [ "t-2" ], cursor: "cursor-2") ])

    assert_equal %w[cursor-1 page-2], fake.asked("/transactions/sync").map { _1["cursor"] }
    assert_equal "cursor-2", @connection.reload.sync_cursor
    assert_equal [ "category", [ -1250 ] ], found("t-1").then { [ _1.filed_as, _1.slices.map(&:amount_cents) ] }
    assert found("t-2").void?
    assert_equal [ "t-3" ], @import.new_transactions.map(&:mercury_id)
  end

  test "when the data changes between pages it starts again from the first, and nothing is doubled" do
    @connection.update!(sync_cursor: "saved")
    fake = import([ sync(added: [ row("t-1", 10) ], cursor: "page-2", has_more: true), Plaid::Client::RESTART,
                    sync(added: [ row("t-1", 11) ], cursor: "page-2b", has_more: true), sync(added: [ row("t-2", 5) ], cursor: "done") ])
    assert @import.ok?, @import.error
    assert_equal %w[saved page-2 saved page-2b], fake.asked("/transactions/sync").map { _1["cursor"] }
    assert_equal [ -1100, -500 ], [ found("t-1").amount_cents, found("t-2").amount_cents ]
    assert_equal "done", @connection.reload.sync_cursor
  end

  test "a page that fails, or data that never settles, leaves the cursor and the transactions as they were" do
    @connection.update!(sync_cursor: "saved")
    import([ sync(added: [ row("t-1", 10) ], cursor: "page-2", has_more: true), "INTERNAL_SERVER_ERROR" ])
    assert_not @import.ok?
    assert_equal "saved", @connection.reload.sync_cursor
    assert_nil found("t-1")

    fake = import(Plaid::Client::RESTART)
    assert_not @import.ok?
    assert_equal Plaid::Client::MAX_STARTS, fake.asked("/transactions/sync").size
  end

  test "an account with no balances is read, with no balance, not a crash" do
    accounts = { "accounts" => [ { "account_id" => "chk", "name" => "Chk", "mask" => "0000", "type" => "depository", "subtype" => "checking", "balances" => nil } ] }
    import(sync, "/accounts/get" => accounts)
    assert @import.ok?, @import.error
    account = @connection.bank_accounts.find_by!(mercury_id: "chk")
    assert_nil account.current_balance_cents
  end

  test "a date Plaid couldn't be read fails the read cleanly, cursor unsaved" do
    import(sync(added: [ row("t-bad", 5).merge("date" => "not-a-date") ]))
    assert_not @import.ok?
    assert_nil found("t-bad")
    assert_nil @connection.reload.sync_cursor
  end

  test "the cursor isn't saved when a change can't be" do
    import(sync(added: [ row("t-1", 10), row("t-2", "lots") ]))
    assert_not @import.ok?
    assert_nil found("t-1")
    assert_nil @connection.reload.sync_cursor
  end

  test "a read that another one overtook saves nothing twice" do
    overtaken = ->(_body) { PlaidConnection.where(id: @connection.id).update_all(sync_cursor: "theirs"); sync(added: [ row("t-1", 10) ]) }
    import(overtaken)
    assert @import.ok?
    assert_equal [ "theirs", nil, 0 ], [ @connection.reload.sync_cursor, found("t-1"), @import.new_count ]
  end

  test "a pending charge that posts under a new id stays the same transaction, with its filing" do
    import(sync(added: [ row("pending", 40, name: "Diner", pending: true) ]))
    pending = found("pending")
    pending.file!(as: "category", category: categories(:groceries), by: users(:member))
    assert pending.pending?

    # A tip was added, and the two halves come on different pages.
    import([ sync(added: [ row("posted", 48, name: "Diner", was: "pending") ], cursor: "p2", has_more: true), sync(removed: [ "pending" ], cursor: "c2") ])
    assert_equal 0, @import.new_count
    posted = found("posted")
    assert_equal [ pending.id, "sent", -4800, "category", users(:member), [ -4800 ] ],
                 [ posted.id, posted.status, posted.amount_cents, posted.filed_as, posted.filed_by, posted.slices.map(&:amount_cents) ]
    assert_nil found("pending")
    assert_equal 1, @connection.bank_accounts.flat_map(&:bank_transactions).size
  end

  test "a pending charge keeps its split and notes when it posts for the same amount" do
    import(sync(added: [ row("pending", 40, pending: true) ]))
    found("pending").split!(slices: [ { category: categories(:groceries), amount_cents: -3000, note: "Food" },
                                      { category: categories(:rent), amount_cents: -1000, note: "Bulbs" } ], by: users(:admin))
    import(sync(added: [ row("posted", 40, was: "pending") ], removed: [ "pending" ], cursor: "c2"))
    assert_equal [ "category", [ [ -3000, "Food" ], [ -1000, "Bulbs" ] ] ], found("posted").then { [ _1.filed_as, _1.slices.map { |s| [ s.amount_cents, s.note ] } ] }

    # The posted amount changes after all: back to the tray, parts kept as a draft.
    import(sync(modified: [ row("posted", 45, was: "pending") ], cursor: "c3"))
    assert found("posted").draft_slices?
  end

  test "the posted half can come in a later read than the pending one's removal" do
    import(sync(added: [ row("pending", 40, pending: true) ]))
    found("pending").file!(as: "category", category: categories(:groceries), by: users(:admin))
    import(sync(removed: [ "pending" ], cursor: "c2"))
    assert found("pending").void?
    assert_equal 0, spent
    import(sync(added: [ row("posted", 40, was: "pending") ], cursor: "c3"))
    assert_equal [ "sent", "category" ], found("posted").then { [ _1.status, _1.filed_as ] }
    assert_equal(-4000, spent)
  end

  test "a hold that comes and goes in one read never shows" do
    import([ sync(added: [ row("hold", 100, pending: true) ], cursor: "p2", has_more: true), sync(removed: [ "hold" ], cursor: "c1") ])
    assert_equal 0, @import.new_count
    assert_nil found("hold")
  end

  test "rules file what's new, and what was waiting once it posts under its real name" do
    @budget.filing_rules.create!(match: "netflix", filed_as: "category", category: categories(:groceries))
    import(sync(added: [ row("a", 9.99, name: "Netflix"), row("b", 9.99, name: "Card purchase", pending: true) ]))
    assert_equal [ "rule", nil ], [ found("a").filed_via, found("b").filed_via ]
    import(sync(added: [ row("b2", 9.99, name: "Netflix", was: "b") ], removed: [ "b" ], cursor: "c2"))
    assert_equal "rule", found("b2").filed_via
  end

  test "nothing's ready just after connecting: no cursor, no error, and not complete" do
    import(sync(cursor: "", status: "NOT_READY"))
    assert @import.ok?, @import.error
    assert_not @import.complete?
    assert_nil @connection.reload.sync_cursor
  end

  test "a bank that wants signing in again says so, and a read that works clears it" do
    item = FakePlaid::BANK["/item/get"].deep_dup.tap { _1["item"]["error"] = { "error_code" => "ITEM_LOGIN_REQUIRED" } }
    fake = import(sync, "/item/get" => item)
    assert_match "wants you to sign in again", @import.error
    assert_empty fake.asked("/transactions/sync")
    assert @connection.reload.needs_sign_in?
    assert @connection.failing?

    import(sync)
    assert_not @connection.reload.needs_sign_in?
    assert_not @connection.failing?
  end

  test "a bank Plaid has forgotten isn't asked about again" do
    import(sync, "/item/get" => "ITEM_NOT_FOUND")
    assert_match "isn't connected any more", @import.error
    assert_not @connection.reload.token?
    assert_empty PlaidConnection.readable
  end

  test "tokens and secrets stay out of errors and logs" do
    log = StringIO.new
    was, Rails.logger = Rails.logger, ActiveSupport::Logger.new(log)
    import(sync, "/accounts/get" => "INVALID_API_KEYS")
    [ @import.error, @connection.reload.last_error, log.string, @connection.inspect ].each do |text|
      assert_no_match(/access-sandbox-secret|plaid-server-secret/, text)
    end
    assert_match "INVALID_API_KEYS", log.string
    assert_no_match "access-sandbox-secret", PlaidConnection.connection.select_value("SELECT access_token FROM plaid_connections WHERE id = #{@connection.id}")
  ensure
    Rails.logger = was
  end

  test "connected again, its accounts and transactions pair up with their new ids" do
    import(sync(added: [ row("t-1", 10, name: "Kroger"), row("t-2", 10, name: "Shell"), row("t-3", 7, name: "Diner", pending: true), row("t-4", 3, name: "Hold", pending: true) ]))
    found("t-1").file!(as: "category", category: categories(:groceries), by: users(:admin))
    before = @connection.bank_accounts.order(:id).pluck(:id)

    @connection.relink!(access_token: "access-sandbox-new", item_id: "item-2")
    accounts = { "accounts" => FakePlaid::BANK["/accounts/get"]["accounts"].map { _1.merge("account_id" => "new-#{_1['account_id']}") } }
    again = [ row("n-2", 10, name: "Shell", account: "new-chk"), row("n-1", 10, name: "Kroger", account: "new-chk"),
              row("n-3", 7, name: "Diner", account: "new-chk", date: Date.current + 1), row("n-5", 1, account: "new-chk") ]
    import(sync(added: again), "/accounts/get" => accounts)

    assert_equal before, @connection.bank_accounts.order(:id).pluck(:id)
    assert_equal [ "n-5" ], @import.new_transactions.map(&:mercury_id)
    assert_equal [ "Kroger", "category" ], found("n-1").then { [ _1.payee, _1.filed_as ] }
    assert_equal [ "Shell", nil ], found("n-2").then { [ _1.payee, _1.filed_as ] }
    assert_equal "sent", found("n-3").status
    assert found("#{PlaidConnection::RELINKED}t-4").void?
  end

  test "an account another connection already reads starts left out of the budget" do
    import(sync)
    other = @budget.plaid_connections.create!(name: "Sam's sign-in", item_id: "item-2", access_token: "access-2")
    twin = nil
    accounts = { "accounts" => FakePlaid::BANK["/accounts/get"]["accounts"].map { _1.merge("account_id" => "x-#{_1['account_id']}") } }
    accounts["accounts"][1]["mask"] = "4444"
    FakePlaid.new("/accounts/get" => accounts).install { twin = PlaidImport.new(other).run }
    assert_equal [ "x-chk" ], twin.already_here.map(&:mercury_id)
    assert_equal [ [ "x-card", true ], [ "x-chk", false ] ], other.bank_accounts.order(:mercury_id).pluck(:mercury_id, :included)
  end

  test "Mercury through Plaid doesn't count beside Mercury's own connection" do
    accounts = FakePlaid::BANK["/accounts/get"].deep_dup
    accounts["accounts"][0]["mask"] = bank_accounts(:smiths_checking).last_four
    import(sync, "/accounts/get" => accounts, "/item/get" => { "item" => { "institution_id" => "ins_m", "institution_name" => "Mercury" } })
    assert_equal 1, @import.already_here.size
  end

  private

  def sync(...) = FakePlaid.sync(...)
  def row(...) = FakePlaid.row(...)
  def found(id) = @budget.bank_transactions.find_by(mercury_id: id)

  def spent
    TransactionSlice.joins(:bank_transaction).merge(BankTransaction.counted.where(bank_account: @connection.bank_accounts)).sum(:amount_cents)
  end

  # Reads @connection once, with `answer` from /transactions/sync.
  def import(answer, routes = {})
    fake = FakePlaid.new(routes.merge("/transactions/sync" => answer))
    fake.install { @import = PlaidImport.new(PlaidConnection.find(@connection.id)).run }
    fake
  end
end
