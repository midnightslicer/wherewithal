require "test_helper"

# How much each main page may ask the database. The limits are what the pages
# take today: going over one usually means an N+1, or the layout or a filter
# looking something up again. Every page is also asked for with more of
# everything on it, which mustn't cost a single query more.
class QueryCountTest < ActionDispatch::IntegrationTest
  LIMITS = {
    "/" => 17, "/plan" => 11, "/activity" => 10, "/rules" => 8, "/banks" => 10,
    "/budget" => 11, "/agents" => 7, "/account" => 5, "/account/notifications" => 6
  }.freeze
  API_LIMITS = {
    "/api/v1" => 12, "/api/v1/transactions" => 8, "/api/v1/months/current" => 11, "/api/v1/categories" => 4,
    "/api/v1/income" => 7, "/api/v1/rules" => 5, "/api/v1/accounts" => 4
  }.freeze

  setup do
    @budget = budgets(:smiths)
    @member = users(:member)
    @key = @budget.api_keys.create!(user: @member, name: "Hermes", can_change: true, last_used_at: Time.current)
    add_more 1
  end

  test "the main pages stay within their queries, however much is on them" do
    sign_in @member
    get root_path
    few = LIMITS.keys.index_with { |path| queries { get path } }
    add_more 5
    LIMITS.each { |path, limit| assert_within limit, few[path], path, queries { get path } }
  end

  test "so does the API" do
    auth = { "Authorization" => "Bearer #{@key.token}" }
    get "/api/v1", headers: auth
    few = API_LIMITS.keys.index_with { |path| queries { get path, headers: auth } }
    add_more 5
    API_LIMITS.each { |path, limit| assert_within limit, few[path], path, queries { get path, headers: auth } }
  end

  test "a batch of filings reads what it needs together" do
    reads = ->(count) do
      ids = Array.new(count) { transaction("Batch #{it}").id }
      queries(/\ASELECT/) do
        post "/api/v1/filings", params: { filings: ids.map { { transaction_id: _1, file_as: "category", category_id: categories(:groceries).id } } },
                                headers: { "Authorization" => "Bearer #{@key.token}" }, as: :json
      end.size
    end
    reads.(2) # the first also tells everyone about a category over its plan
    assert_equal reads.(2), reads.(12)
  end

  private

  def assert_within(limit, few, path, many)
    assert_response :success, path
    assert_operator many.size, :<=, limit, "#{path} ran #{many.size} queries:\n#{many.join("\n")}"
    assert_equal few.size, many.size, "#{path} runs more queries when there's more on it:\n#{(many - few).join("\n")}"
  end

  # What reached the database, not what the query cache answered.
  def queries(only = //, &)
    seen = []
    ActiveRecord::Base.connection.clear_query_cache # tests keep it from one request to the next
    note = ->(event) do
      sql = event.payload[:sql]
      seen << sql unless event.payload[:cached] || %w[SCHEMA TRANSACTION].include?(event.payload[:name]) || !sql.match?(only)
    end
    ActiveSupport::Notifications.subscribed(note, "sql.active_record", &)
    seen
  end

  # `count` more of everything the pages list, each with its own person.
  def add_more(count)
    @made ||= 0
    count.times do
      n = @made += 1
      person = User.create!(email: "person#{n}@example.test", password: "password123456", first_name: "Person #{n}")
      person.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png", content_type: "image/png")
      @budget.budget_memberships.create!(user: person)
      @budget.api_keys.create!(user: person, name: "Agent #{n}")
      @member.budgets << Budget.create!(name: "Budget #{n}")
      category = @budget.categories.create!(name: "Category #{n}", amount: "50")
      @budget.income_sources.create!(name: "Tips #{n}", amount: "100", frequency: "varies", plans_on: "last_month")
      connection = @budget.mercury_connections.create!(name: "Bank #{n}", api_token: "token-#{n}", added_by: person,
                                                       organization_kind: "personal", organization_name: "Bank #{n}")
      @budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "more-#{n}", name: "Checking #{n}", kind: "checking")
      plaid = @budget.plaid_connections.create!(name: "Other bank #{n}", item_id: "item-#{n}", access_token: "access-#{n}", added_by: person)
      @budget.bank_accounts.create!(plaid_connection: plaid, mercury_id: "other-#{n}", name: "Card #{n}", account_type: "credit")
      transaction("Waiting #{n}")
      sorted = transaction("Shop #{n}")
      sorted.file!(as: "category", category: category, by: person)
      FilingRule.learn(sorted, by: person)
      MixedPayee.mark!(transaction("Everything store #{n}"), by: person)
    end
  end

  def transaction(payee)
    @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: SecureRandom.uuid, counterparty_name: payee,
                                      amount_cents: -1_000, status: "sent", occurred_at: Time.current, occurred_on: Date.current)
  end
end
