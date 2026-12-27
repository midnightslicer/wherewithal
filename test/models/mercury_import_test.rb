require "test_helper"

class MercuryImportTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    @connection = @budget.mercury_connections.create!(name: "Business", api_token: "abc123", added_by: users(:admin))
    @routes = {
      "/organization" => { "organization" => { "kind" => "business", "legalBusinessName" => "Smith Farms LLC",
                                               "dbas" => [ { "dbaName" => "Smith Farms", "dbaIsDefault" => true } ] } },
      "/accounts" => { "accounts" => [ { "id" => "acct-1", "name" => "Mercury Checking", "accountNumber" => "123456789",
                                         "kind" => "checking", "status" => "active", "currentBalance" => 1500.25, "availableBalance" => 1400 } ],
                       "page" => {} },
      "/credit" => { "accounts" => [ { "id" => "credit-1", "status" => "active", "currentBalance" => 210.5, "availableBalance" => 9789.5 } ] },
      "/transactions" => { "transactions" => [
        { "id" => "t-1", "accountId" => "acct-1", "amount" => -42.17, "status" => "sent", "kind" => "debitCardTransaction",
          "counterpartyName" => "KROGER 512", "bankDescription" => "KROGER #512 SPRINGFIELD", "postedAt" => 1.day.ago.iso8601,
          "createdAt" => 2.days.ago.iso8601 },
        { "id" => "t-2", "accountId" => "credit-1", "amount" => -9.99, "status" => "pending", "counterpartyName" => "Netflix",
          "createdAt" => 1.day.ago.iso8601 },
        { "id" => "t-3", "accountId" => "acct-unknown", "amount" => 2000, "status" => "sent", "counterpartyName" => "Payroll",
          "createdAt" => 1.day.ago.iso8601 }
      ], "page" => {} }
    }
  end

  test "reads the organization, accounts, credit and transactions" do
    FakeMercury.new(@routes).install do |mercury|
      import = MercuryImport.new(@connection).run
      assert import.ok?, import.error
      assert_equal 3, import.new_count
      assert_equal "Bearer secret-token:abc123", mercury.requests.first.first["Authorization"]
      start = mercury.requests.map(&:last).find { _1.path.end_with?("/transactions") }.query
      assert_includes start, "start=#{Date.current.prev_month.beginning_of_month.iso8601}"
    end

    @connection.reload
    assert_equal [ "business", "Mercury Smith Farms" ], [ @connection.organization_kind, @connection.label ]
    checking = @connection.bank_accounts.find_by!(mercury_id: "acct-1")
    assert_equal [ "6789", 150_025 ], [ checking.last_four, checking.current_balance_cents ]
    assert_equal -21_050, @connection.bank_accounts.find_by!(mercury_id: "credit-1").current_balance_cents
    assert_equal "Other Mercury account", @connection.bank_accounts.find_by!(mercury_id: "acct-unknown").name

    kroger = @budget.bank_transactions.find_by!(mercury_id: "t-1")
    assert_equal [ -4217, "KROGER 512", "sent" ], [ kroger.amount_cents, kroger.payee, kroger.status ]
  end

  test "reading again updates what changed, keeps the filing, and never duplicates" do
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    netflix = @budget.bank_transactions.find_by!(mercury_id: "t-2")
    netflix.file!(as: "category", category: categories(:groceries), by: users(:admin))

    @routes["/transactions"]["transactions"][1].merge!("status" => "sent", "amount" => -10.99)
    import = FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert_equal 0, import.new_count
    netflix.reload
    assert_equal [ "sent", -1099, categories(:groceries) ], [ netflix.status, netflix.amount_cents, netflix.single_category ]
    assert_equal 3, @budget.bank_transactions.where(mercury_id: %w[t-1 t-2 t-3]).count
  end

  test "a changed charge amount returns a split to the tray with its slices as a draft" do
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    transaction = @budget.bank_transactions.find_by!(mercury_id: "t-1")
    transaction.split!(slices: [ { category: categories(:groceries), amount_cents: -3000 },
                                 { category: categories(:rent), amount_cents: -1217 } ], by: users(:admin))
    @routes["/transactions"]["transactions"][0]["status"] = "sent"
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert_equal "category", transaction.reload.filed_as
    @routes["/transactions"]["transactions"][0]["amount"] = -45.00
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert transaction.reload.draft_slices?
    assert transaction.split_changed?
    assert_nil transaction.filed_as
    assert_nil transaction.filed_by
    assert_nil transaction.filed_via
    assert_nil transaction.filed_by_agent
    assert_equal [ -3000, -1217 ], transaction.slices.map(&:amount_cents)
    assert_equal -283, transaction.slices_left_cents
  end

  test "a changed amount on a one-category filing keeps it filed, with the new amount" do
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    transaction = @budget.bank_transactions.find_by!(mercury_id: "t-1")
    transaction.file!(as: "category", category: categories(:groceries), by: users(:admin))
    @routes["/transactions"]["transactions"][0]["amount"] = -50.17 # a tip added when it posted
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    transaction.reload
    assert_equal [ "category", categories(:groceries), -5017 ], [ transaction.filed_as, transaction.single_category, transaction.amount_cents ]
    assert_equal [ -5017 ], transaction.slices.map(&:amount_cents)
  end

  test "new transactions a rule matches are filed on arrival" do
    @budget.filing_rules.create!(match: "netflix", filed_as: "category", category: categories(:groceries))
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert_equal "rule", @budget.bank_transactions.find_by!(mercury_id: "t-2").filed_via
  end

  test "a card's autopay (out of checking, into the card) is filed as a transfer on arrival" do
    day = 1.day.ago.iso8601
    @routes["/accounts"]["accounts"][0]["name"] = "Mercury Checking ••6789"
    @routes["/transactions"]["transactions"] += [
      { "id" => "pay-out", "accountId" => "acct-1", "amount" => -21.03, "status" => "sent", "kind" => "other",
        "counterpartyName" => "Mercury Credit", "bankDescription" => "IO AUTOPAY", "postedAt" => day, "createdAt" => day },
      { "id" => "pay-in", "accountId" => "credit-1", "amount" => 21.03, "status" => "sent", "kind" => "other",
        "counterpartyName" => "Mercury Checking ••6789", "bankDescription" => "IO AUTOPAY", "postedAt" => day, "createdAt" => day },
      { "id" => "cashback", "accountId" => "acct-1", "amount" => 0.32, "status" => "sent", "kind" => "other",
        "counterpartyName" => "Mercury IO Cashback", "postedAt" => day, "createdAt" => day },
      # A refund the same size as a charge on another account names a shop: not a transfer.
      { "id" => "refund", "accountId" => "acct-1", "amount" => 9.99, "status" => "sent",
        "counterpartyName" => "Netflix", "postedAt" => day, "createdAt" => day }
    ]
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }

    transfers = @budget.bank_transactions.where(mercury_id: %w[pay-out pay-in])
    assert_equal [ [ "transfer", "rule" ] ] * 2, transfers.map { [ _1.filed_as, _1.filed_via ] }
    assert_nil @budget.bank_transactions.find_by!(mercury_id: "cashback").filed_as
    assert_nil @budget.bank_transactions.find_by!(mercury_id: "refund").filed_as
    assert_equal "Mercury Checking ••6789", @connection.bank_accounts.find_by!(mercury_id: "acct-1").label # not ••6789 twice
  end

  test "a connection says it's Mercury, once" do
    assert_equal "Mercury Business", @connection.label
    @connection.name = "My Mercury"
    assert_equal "My Mercury", @connection.label
  end

  test "a refused token says so in plain words and marks the connection" do
    import = FakeMercury.new("/organization" => 401).install { MercuryImport.new(@connection).run }
    assert_not import.ok?
    assert_match "Mercury Business's token wasn't accepted", import.error
    assert @connection.reload.failing?
  end

  test "a token refused at /credit (as Mercury does for personal accounts) just has no credit accounts" do
    @routes["/credit"] = 403
    import = FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert import.ok?, import.error
    assert_not @connection.reload.failing?
  end

  test "a personal organization doesn't ask for credit accounts" do
    @routes["/organization"] = { "organization" => { "kind" => "personal" } }
    mercury = FakeMercury.new(@routes)
    import = mercury.install { MercuryImport.new(@connection).run }
    assert import.ok?, import.error
    assert_equal "personal", @connection.reload.organization_kind
    assert_not mercury.requests.any? { |_request, uri| uri.path.end_with?("/credit") }
  end

  test "a $0 row a rule matches is filed, and the ones after it too" do
    @budget.filing_rules.create!(match: "netflix", filed_as: "category", category: categories(:groceries))
    @budget.filing_rules.create!(match: "payroll", filed_as: "income")
    @routes["/transactions"]["transactions"][1]["amount"] = 0
    import = FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert import.ok?, import.error
    netflix, payroll = %w[t-2 t-3].map { |id| @budget.bank_transactions.find_by!(mercury_id: id) }
    assert_equal [ "category", 0, "income" ], [ netflix.filed_as, netflix.slices.sole.amount_cents, payroll.filed_as ]

    # The real amount arrives: it's still that category.
    @routes["/transactions"]["transactions"][1]["amount"] = -9.99
    FakeMercury.new(@routes).install { MercuryImport.new(@connection).run }
    assert_equal [ "category", [ -999 ] ], netflix.reload.then { [ _1.filed_as, _1.slices.map(&:amount_cents) ] }
  end
end
