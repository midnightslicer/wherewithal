require "test_helper"

# Connecting banks other than Mercury: Plaid Link opens on a page of ours,
# and the server swaps what it hands back for an access token.
class PlaidConnectionsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    FakePlaid.configure!
    Setting.set("app_url", "http://www.example.com")
    @budget = budgets(:smiths)
    sign_in users(:member)
  end

  test "without Plaid keys nothing about it is offered, and its pages lead back to Banks" do
    %w[plaid_client_id plaid_secret].each { Setting.set(_1, nil) }
    get bank_accounts_path
    assert_response :success
    assert_select "a[href*=plaid]", 0
    assert_select "p", /The Mercury accounts The Smiths reads from/
    assert_no_match(/plaid/i, response.body)

    FakePlaid.new.install do |fake|
      get new_plaid_connection_path
      assert_redirected_to bank_accounts_path
      post plaid_connections_path, params: { budget_id: @budget.id, public_token: "p" }
      assert_redirected_to bank_accounts_path
      assert_empty fake.requests
    end
  end

  test "the page opens Link with a token made for this person, in a policy of its own" do
    get bank_accounts_path
    assert_select "a[href='#{new_plaid_connection_path}'][data-turbo=false]", /Connect a bank/
    assert_no_match "plaid.com", response.headers["Content-Security-Policy"]

    fake = FakePlaid.new
    fake.install { get new_plaid_connection_path }
    assert_response :success
    assert_select "[data-controller=plaid-link][data-plaid-link-token-value=link-sandbox-123]"
    assert_select "meta[name=turbo-visit-control][content=reload]"
    asked = fake.asked("/link/token/create").sole
    assert_equal [ [ "transactions" ], users(:member).id.to_s ], [ asked["products"], asked.dig("user", "client_user_id") ]
    assert_includes 29..62, asked.dig("transactions", "days_requested")
    assert_not asked.key?("redirect_uri"), "plain http isn't somewhere a bank can send people back to"

    policy = response.headers["Content-Security-Policy"]
    assert_match %r{script-src 'self' https://cdn.plaid.com/link/v2/stable/link-initialize.js;}, policy
    assert_match %r{frame-src 'self' https://cdn.plaid.com;}, policy
    assert_match %r{connect-src [^;]*https://sandbox.plaid.com}, policy
    assert_no_match(/script-src[^;]*unsafe-inline/, policy)
  end

  test "connecting swaps the token on the server, reads the bank and says what came in" do
    fake = FakePlaid.new("/transactions/sync" => FakePlaid.sync(added: [ FakePlaid.row("t-1", 12.34) ]))
    fake.install { post plaid_connections_path, params: { budget_id: @budget.id, public_token: "public-1" } }
    assert_redirected_to bank_accounts_path
    assert_equal "Connected First Platypus Bank: 2 accounts and 1 transaction.", flash[:notice]
    assert_equal [ { "public_token" => "public-1" } ], fake.asked("/item/public_token/exchange")

    connection = @budget.plaid_connections.sole
    assert_equal [ "access-sandbox-secret", users(:member) ], [ connection.access_token, connection.added_by ]
    assert_no_enqueued_jobs only: PlaidCatchUpJob

    follow_redirect!
    assert_select "##{dom_id(connection)}" do
      assert_select ".item-name", "Plaid Checking ••0000"
      assert_select ".item-meta", /Owed \$410.29/
    end
    assert_no_match(/access-sandbox|plaid-server-secret/, response.body)
    get root_path
    assert_select ".item-name, .tray-item", /Shop/
  end

  test "a bank whose history isn't ready is read again soon, until it is" do
    FakePlaid.new("/transactions/sync" => FakePlaid.sync(cursor: "", status: "NOT_READY")).install do
      post plaid_connections_path, params: { budget_id: @budget.id, public_token: "p" }
    end
    assert_match "More are on their way", flash[:notice]
    assert_enqueued_jobs 1, only: PlaidCatchUpJob

    ready = FakePlaid.new("/transactions/sync" => [ FakePlaid.sync(added: [ FakePlaid.row("t-1", 1) ], status: "INITIAL_UPDATE_COMPLETE"),
                                                    FakePlaid.sync(added: [ FakePlaid.row("t-2", 2) ], cursor: "c2") ])
    ready.install { 3.times { perform_enqueued_jobs only: PlaidCatchUpJob } }
    assert_equal 2, ready.asked("/transactions/sync").size
    assert_equal 2, @budget.bank_transactions.where(mercury_id: %w[t-1 t-2]).count
    assert_no_enqueued_jobs only: PlaidCatchUpJob
  end

  test "it never lands on a budget someone switched to meanwhile" do
    FakePlaid.new.install do |fake|
      post plaid_connections_path, params: { budget_id: budgets(:joneses).id, public_token: "p" }
      assert_match "nothing was connected", flash[:alert]
      assert_empty fake.requests
    end
    assert_empty PlaidConnection.all
  end

  test "when Plaid turns something down, it says what didn't change" do
    FakePlaid.new("/link/token/create" => "INVALID_API_KEYS").install { get new_plaid_connection_path }
    assert_redirected_to bank_accounts_path
    assert_match "Nothing changed.", flash[:alert]
    FakePlaid.new("/item/public_token/exchange" => "INVALID_PUBLIC_TOKEN").install { post plaid_connections_path, params: { budget_id: @budget.id, public_token: "p" } }
    assert_match "Nothing was connected.", flash[:alert]
    assert_empty PlaidConnection.all
  end

  test "a bank that can't be kept is handed back to Plaid" do
    connect # the same item_id a second time can't be saved
    assert_enqueued_with(job: PlaidForgetJob) do
      FakePlaid.new.install { post plaid_connections_path, params: { budget_id: @budget.id, public_token: "p" } }
    end
    assert_redirected_to bank_accounts_path
    assert_match "already connected", flash[:alert]
  end

  test "coming back from the bank's own page carries on with the same token" do
    Setting.set("app_url", "https://www.example.com")
    https!
    fake = FakePlaid.new
    fake.install { get new_plaid_connection_path }
    assert_equal "https://www.example.com/banks/plaid/return", fake.asked("/link/token/create").sole["redirect_uri"]

    get plaid_return_path(oauth_state_id: "abc")
    assert_response :success
    assert_select "[data-plaid-link-token-value=link-sandbox-123][data-plaid-link-received-redirect-uri-value='https://www.example.com/banks/plaid/return?oauth_state_id=abc']"
    assert_match "cdn.plaid.com", response.headers["Content-Security-Policy"]
    assert_select "form[action='#{plaid_connections_path}'] input[name=budget_id][value='#{@budget.id}']"

    reset!
    sign_in users(:member)
    https!
    get plaid_return_path(oauth_state_id: "abc")
    assert_redirected_to bank_accounts_path
    assert_match "run out", flash[:alert]
  end

  test "signing in again uses the same connection and token" do
    connection = connect
    connection.record_sign_in_needed!("First Platypus Bank wants you to sign in again.")
    get bank_accounts_path
    assert_select "##{dom_id(connection)} a[href='#{edit_plaid_connection_path(connection)}']", "Sign in again"
    get root_path
    assert_select ".page-alert", /wants you to sign in again/

    fake = FakePlaid.new
    fake.install do
      get edit_plaid_connection_path(connection)
      assert_select "h1", "Sign in to First Platypus Bank again"
      assert_select "form[action='#{plaid_connection_path(connection)}'] input[name=_method][value=patch]"
      patch plaid_connection_path(connection), params: { budget_id: @budget.id, public_token: "p" }
    end
    asked = fake.asked("/link/token/create").sole
    assert_equal "access-sandbox-secret", asked["access_token"]
    assert_not asked.key?("products")
    assert_empty fake.asked("/item/public_token/exchange")
    assert_equal "First Platypus Bank is reading again.", flash[:notice]
    assert_not connection.reload.failing?

    fake.install { get edit_plaid_connection_path(connection) }
    assert_equal({ "account_selection_enabled" => true }, fake.asked("/link/token/create").last["update"])
  end

  test "a bank Plaid forgot is connected again in place; a different one isn't mixed in" do
    connection = connect
    connection.record_gone!("Gone.")
    get bank_accounts_path
    assert_select "##{dom_id(connection)} a", "Connect it again"

    other = { "item" => { "institution_id" => "ins_9", "institution_name" => "Another", "error" => nil } }
    assert_enqueued_with(job: PlaidForgetJob) do
      FakePlaid.new("/item/get" => other).install { patch plaid_connection_path(connection), params: { public_token: "p" } }
    end
    assert_match "different bank", flash[:alert]
    assert_not connection.reload.token?

    again = { "access_token" => "access-sandbox-new", "item_id" => "item-2" }
    FakePlaid.new("/item/public_token/exchange" => again).install { patch plaid_connection_path(connection), params: { public_token: "p" } }
    assert_equal [ "access-sandbox-new", "item-2", 2 ], connection.reload.then { [ _1.access_token, _1.item_id, _1.bank_accounts.count ] }
  end

  test "renaming one leaves Plaid out of it" do
    connection = connect
    FakePlaid.new.install do |fake|
      patch plaid_connection_path(connection), params: { plaid_connection: { name: "Joint" } }
      assert_empty fake.requests
    end
    assert_equal "Joint", connection.reload.label
  end

  test "disconnecting takes its transactions, and Plaid is told, with the token never in the clear" do
    connection = connect(added: [ FakePlaid.row("t-1", 5) ])
    assert_enqueued_jobs(1, only: PlaidForgetJob) { delete plaid_connection_path(connection) }
    assert_equal "Disconnected First Platypus Bank. Its accounts and transactions are gone from The Smiths.", flash[:notice]
    assert_not BankTransaction.exists?(mercury_id: "t-1")
    assert_no_match "access-sandbox-secret", enqueued_jobs.to_s

    fake = FakePlaid.new
    fake.install { perform_enqueued_jobs only: PlaidForgetJob }
    assert_equal [ { "access_token" => "access-sandbox-secret" } ], fake.asked("/item/remove")
  end

  test "Plaid is told again when it couldn't be reached, but not when it had forgotten already" do
    FakePlaid.new("/item/remove" => "INTERNAL_SERVER_ERROR").install do
      assert_enqueued_jobs(1, only: PlaidForgetJob) { PlaidForgetJob.perform_now(ActiveRecord::Encryption.encryptor.encrypt("a")) }
    end
    clear_enqueued_jobs
    FakePlaid.new("/item/remove" => "ITEM_NOT_FOUND").install { PlaidForgetJob.perform_now(ActiveRecord::Encryption.encryptor.encrypt("a")) }
    assert_no_enqueued_jobs only: PlaidForgetJob
  end

  test "a forget job for a token encrypted under other keys is dropped, not retried" do
    PlaidForgetJob.perform_now("not-a-real-ciphertext")
    assert_no_enqueued_jobs only: PlaidForgetJob
  end

  test "deleting a budget tells Plaid too" do
    connect
    assert_enqueued_jobs(1, only: PlaidForgetJob) { @budget.reload.destroy! }
    assert_empty PlaidConnection.all
  end

  test "another budget's bank is a 404" do
    theirs = budgets(:joneses).plaid_connections.create!(name: "Theirs", item_id: "item-9", access_token: "access-9")
    FakePlaid.new.install do |fake|
      get edit_plaid_connection_path(theirs)
      assert_response :not_found
      patch plaid_connection_path(theirs), params: { plaid_connection: { name: "Mine now" } }
      assert_response :not_found
      patch plaid_connection_path(theirs), params: { public_token: "p" }
      assert_response :not_found
      delete plaid_connection_path(theirs)
      assert_response :not_found
      assert_empty fake.requests
    end
    assert_equal "Theirs", theirs.reload.name
  end

  test "a refresh reads Mercury and every other bank, and one failing doesn't stop the rest" do
    connection = connect
    @budget.update_columns(synced_at: 3.hours.ago)
    @budget.mercury_connections.destroy_all
    assert_includes BankRefresh.due, @budget
    assert_enqueued_with(job: BankRefreshJob) { post bank_refresh_path }

    @budget.reload.mercury_connections.create!(name: "Personal", api_token: "t", organization_kind: "personal")
    fake = FakePlaid.new
    result = FakeMercury.new("/accounts" => 401).install { fake.install { @budget.refresh.automatic! } }
    assert_equal :done, result.status
    assert_equal 1, result.errors.size
    assert_equal [ "cursor-1" ], fake.asked("/transactions/sync").map { _1["cursor"] }
    assert_not connection.reload.failing?

    Setting.set("plaid_secret", nil)
    Current.settings = nil
    assert_empty PlaidConnection.readable
    get bank_accounts_path
    assert_select "##{dom_id(connection)} [role=alert]", /Plaid keys are gone/
  end

  test "a Mercury and a Plaid connection with the same id each tell people when they stop" do
    mercury = mercury_connections(:smiths_personal)
    plaid = @budget.plaid_connections.create!(id: mercury.id, name: "Chase", item_id: "i", access_token: "a")
    failed = [ mercury, plaid ].map { |connection| connection.record_failure!("Stopped."); Struct.new(:connection, :error).new(connection, "Stopped.") }
    assert_difference -> { AlertSent.count }, 2 do
      BudgetAlerts.new(@budget).after_import([], failures: failed + failed)
    end
  end

  test "agents see its accounts and transactions, and never its token" do
    connect(added: [ FakePlaid.row("t-1", 5, category: "FOOD_AND_DRINK_GROCERIES") ])
    key = @budget.api_keys.create!(user: users(:member), name: "Hermes")
    auth = { "Authorization" => "Bearer #{key.token}" }
    get api_v1_accounts_path, headers: auth
    card = response.parsed_body["accounts"].find { _1["last_four"] == "3333" }
    assert_equal [ "First Platypus Bank", "credit", -41_029 ], card.values_at("connection", "account_type", "current_balance_cents")
    assert_no_match(/access-sandbox|item-1|cursor-1/, response.body)
    get api_v1_transactions_path, headers: auth
    assert_equal "Food and drink groceries", response.parsed_body["transactions"].find { _1["payee"] == "Shop" }["mercury_category"]
  end

  test "the spreadsheet has its transactions, and brings a changed filing back" do
    connect(added: [ FakePlaid.row("t-1", 5) ])
    csv = TransactionsCsv.generate(@budget, from: Date.current, to: Date.current, account: @budget.bank_accounts.find_by!(mercury_id: "chk"))
    row = CSV.parse(csv.delete_prefix("\uFEFF"), headers: true).first
    assert_equal [ "Shop", "-5.00", "t-1", "chk", "To sort" ], row.values_at("Payee", "Amount", "Transaction ID", "Account ID", "Filed as")
    TransactionsCsv::Import.new(@budget, csv.sub("To sort", "Transfer"), by: users(:member)).apply!
    assert_equal "transfer", @budget.bank_transactions.find_by!(mercury_id: "t-1").filed_as
  end

  test "the Plaid secret is saved in Settings and never sent back" do
    sign_in users(:admin)
    get admin_settings_path
    assert_select "#plaid input[name='settings[plaid_client_id]'][value=client-id]"
    assert_select "#plaid code", "http://www.example.com/banks/plaid/return"
    assert_no_match "plaid-server-secret", response.body
    patch admin_settings_path, params: { settings: { plaid_client_id: "client-id", plaid_env: "sandbox", plaid_secret: "" } }
    assert_equal "plaid-server-secret", Setting.get("plaid_secret")
    patch admin_settings_path, params: { settings: { clear_plaid_secret: "1" } }
    assert_not AppSettings.plaid_configured?
  end

  private

  def connect(added: [])
    FakePlaid.new("/transactions/sync" => FakePlaid.sync(added: added)).install do
      post plaid_connections_path, params: { budget_id: @budget.id, public_token: "p" }
    end
    @budget.plaid_connections.sole
  end
end
