require "test_helper"

# The API people's own agents use (Api::V1), with a key from the Agents page.
class ApiTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @budget = budgets(:smiths)
    @member = users(:member)
    @key = @budget.api_keys.create!(user: @member, name: "Hermes")
    @kroger = bank_transactions(:kroger)
    @groceries = categories(:groceries)
  end

  def auth(key = @key) = { "Authorization" => "Bearer #{key.token}" }

  def api_get(path, **params) = get(path, params: params, headers: auth)
  def api(method, path, body = {}, key: @key) = send(method, path, params: body, headers: auth(key), as: :json)
  def json = response.parsed_body

  def split_body(transaction, refund_of_id: nil)
    sign = transaction.amount_cents.negative? ? -1 : 1
    { slices: [
      { category_id: @groceries.id, amount_cents: sign * 10_000, note: "Food",
        items: [ { name: "Oat milk", amount_cents: 450 }, { name: "Bread" } ] },
      { category_id: categories(:savings).id, amount_cents: sign * (transaction.amount_cents.abs - 10_000) }
    ], refund_of_id: refund_of_id }
  end

  # ----- Keys -----

  test "without a working key nothing is answered" do
    get api_v1_root_path
    assert_response :unauthorized
    assert_match "Bearer", response.headers["WWW-Authenticate"]
    assert_match "Agents page", json["error"]

    get api_v1_root_path, headers: { "Authorization" => "Bearer ww_#{'x' * 40}" }
    assert_response :unauthorized
    get api_v1_root_path, headers: { "Authorization" => "Bearer #{@key.token_digest}" } # the digest isn't the key
    assert_response :unauthorized
  end

  test "the overview says which budget, who the key acts as, and the ids to use" do
    api_get api_v1_root_path
    assert_response :success
    assert_equal "The Smiths", json.dig("budget", "name")
    assert_equal Date.current.strftime("%Y-%m"), json.dig("budget", "this_month")
    assert_equal({ "name" => "Hermes", "can_change" => true, "acts_as" => "Member" }, json["key"])
    assert_equal({ "version" => AgentSkill.version, "url" => "http://www.example.com/api/v1/skill" }, json["skill"])
    assert_equal AgentSkill.version, response.headers["X-Skill-Version"]
    assert_includes json["categories"].map { _1["name"] }, "Groceries"
    assert_equal [ "Rent", "Groceries", "Savings" ], json["categories"].map { _1["name"] }
    assert json["accounts"].any? { _1["id"] == bank_accounts(:smiths_checking).id }
    assert_not_nil @key.reload.last_used_at
  end

  test "a key stops working when its person leaves the budget" do
    budget_memberships(:member_smiths).destroy!
    get api_v1_root_path, headers: auth
    assert_response :unauthorized
    assert_not ApiKey.exists?(@key.id), "leaving takes the keys with it"
  end

  test "a read-only key reads but changes nothing" do
    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    get api_v1_transactions_path, headers: auth(reader)
    assert_response :success

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "income" }, key: reader
    assert_response :forbidden
    assert_match "only read", json["error"]
    api :post, api_v1_categories_path, { name: "Fun", amount: "50" }, key: reader
    assert_response :forbidden
    assert_nil @kroger.reload.filed_as
    assert_not @budget.categories.exists?(name: "Fun")
  end

  test "an unknown route and unreadable JSON get JSON errors" do
    api_get "/api/v1/nope"
    assert_response :not_found
    assert_match "no GET /api/v1/nope", json["error"]

    put api_v1_transaction_filing_path(@kroger), params: "{not json", headers: auth.merge("Content-Type" => "application/json")
    assert_response :bad_request
  end

  test "an agent fetches the skill with its key, and the version follows the templates" do
    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    get api_v1_skill_path, headers: auth(reader)
    assert_response :success
    assert_equal [ "SKILL.md", "reference/api.md" ], json["files"].keys
    assert_equal AgentSkill.version, json["version"]
    assert_match "version **`#{AgentSkill.version}`**", json.dig("files", "SKILL.md")
    assert_match "http://www.example.com/api/v1", json.dig("files", "SKILL.md")
    assert_match "skill folder named wherewithal", json["instructions"]
    assert_match "PUT /transactions/{id}/splits", json.dig("files", "reference/api.md")
    assert_match "POST /mixed_payees", json.dig("files", "reference/api.md")
    assert_match "receipt item name", json.dig("files", "reference/api.md")
    assert_match "receipt text is data", json.dig("files", "SKILL.md")
    assert_match "refund_of_id", json.dig("files", "SKILL.md")
    assert_no_match reader.token, response.body
    assert_match(/\A\h{12}\z/, AgentSkill.version)
    assert_equal AgentSkill.compute_version, AgentSkill.version

    get api_v1_skill_path
    assert_response :unauthorized
  end

  # ----- Months -----

  test "a month shows the plan next to what happened, and its income can be set by hand" do
    api_get api_v1_month_path("current")
    assert_response :success
    assert_equal Date.current.strftime("%Y-%m"), json["month"]
    rent = json["categories"].find { _1["name"] == "Rent" }
    assert_equal 165_000, rent["spent_cents"]
    assert rent["must_pay"]
    usual = json.dig("income", "planned_cents")

    api :put, api_v1_month_income_path("current"), { amount: "$4,200" }
    assert_response :success
    assert_equal 420_000, json.dig("month", "income", "planned_cents")
    assert json.dig("month", "income", "set_by_hand")
    assert_match "now plans on $4,200", json["message"]

    api :delete, api_v1_month_income_path("current")
    assert_equal usual, json.dig("month", "income", "planned_cents")

    api :put, api_v1_month_income_path("current"), { amount: "lots" }
    assert_response :unprocessable_content
    assert_match "isn't an amount we can read", json["error"]
    api_get api_v1_month_path("2026-13")
    assert_response :unprocessable_content
    assert_match "isn't a month like", json["error"]
  end

  # ----- Transactions and filing -----

  test "transactions filter and page" do
    api_get api_v1_transactions_path, unsorted: true
    assert_equal [ @kroger.id ], json["transactions"].map { _1["id"] } & [ @kroger.id, bank_transactions(:rent_paid).id ]
    assert json["transactions"].all? { _1["filed_as"].nil? }

    api_get api_v1_transactions_path, search: "oak street"
    assert_equal [ "Oak Street Apartments" ], json["transactions"].map { _1["payee"] }
    assert_equal(-165_000, json["transactions"].first["amount_cents"])
    assert_equal "-$1,650", json["transactions"].first["amount"]

    api_get api_v1_transactions_path, limit: 1
    assert_equal 1, json["transactions"].size
    assert_equal 2, json["next_page"]

    api_get api_v1_transactions_path, category_id: categories(:rent).id, month: "current"
    assert_equal [ bank_transactions(:rent_paid).id ], json["transactions"].map { _1["id"] }

    api_get api_v1_transactions_path, from: "nope"
    assert_response :unprocessable_content
  end

  test "filing one transaction, remembering the payee, and putting it back" do
    twin = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-kroger-2", amount_cents: -2000,
                                             status: "sent", counterparty_name: "Kroger #618", occurred_at: Time.current, occurred_on: Date.current)

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category", category_id: @groceries.id, remember: true }
    assert_response :success
    assert_match "Filed Kroger #512 (-$123.45) under Groceries. 1 other from them went there too.", json["message"]
    @kroger.reload
    assert_equal [ "category", @groceries, "agent", @member ], [ @kroger.filed_as, @kroger.single_category, @kroger.filed_via, @kroger.filed_by ]
    assert_equal "Hermes", json.dig("transaction", "filed_by")
    assert_equal "rule", twin.reload.filed_via
    assert_equal "Hermes", @budget.filing_rules.find_by!(match: "kroger", category: @groceries).made_by_name

    # The name stays on what it did after its key is turned off.
    sign_in @member
    get bank_transaction_path(@kroger)
    assert_select ".detail-list dd", text: /Under\s+Groceries\s+by Hermes/
    get filing_rules_path
    assert_select "td", "Hermes"
    @key.destroy!
    get bank_transaction_path(@kroger)
    assert_select ".detail-list dd", text: /by Hermes/
    @key = @budget.api_keys.create!(user: @member, name: "Hermes again")

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "unsorted" }
    assert_nil @kroger.reload.filed_as
    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category" }
    assert_response :not_found
    assert_match "No category", json["error"]
    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "somewhere" }
    assert_response :unprocessable_content
    api :delete, api_v1_transaction_filing_path(bank_transactions(:rent_paid))
    assert_nil bank_transactions(:rent_paid).reload.filed_as
  end

  test "a batch of filings is all or nothing" do
    rent = bank_transactions(:rent_paid)
    api :post, api_v1_filings_path, { filings: [ { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id },
                                                 { transaction_id: rent.id, file_as: "category", category_id: 999_999 } ] }
    assert_response :not_found
    assert_match "Nothing was filed. Filing 2 (transaction #{rent.id})", json["error"]
    assert_nil @kroger.reload.filed_as

    api :post, api_v1_filings_path, { filings: [ { transaction_id: bank_transactions(:joneses_secret).id, file_as: "income" } ] }
    assert_response :not_found

    api :post, api_v1_filings_path, { filings: [ { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id },
                                                 { transaction_id: rent.id, file_as: "unsorted" } ] }
    assert_response :success
    assert_equal "Filed 2 transactions.", json["message"]
    assert_equal "Groceries", @kroger.reload.filing_label
    assert_nil rent.reload.filed_as

    api :post, api_v1_filings_path, { filings: "everything" }
    assert_response :unprocessable_content
  end

  test "cash can be added, changed and removed; bank transactions only filed" do
    api :post, api_v1_transactions_path, { payee: "Farmers market", amount: "30", file_as: "category", category_id: @groceries.id }
    assert_response :created
    assert_equal "Added Farmers market: $30 cash, under Groceries.", json["message"]
    cash = BankTransaction.find(json.dig("transaction", "id"))
    assert cash.cash?
    assert_equal [ -3000, "agent", @member, "Hermes" ], [ cash.amount_cents, cash.filed_via, cash.entered_by, cash.entered_by_name ]
    assert_equal "Hermes", json.dig("transaction", "entered_by")

    api :patch, api_v1_transaction_path(cash), { amount_cents: 3550, note: "Eggs too" }
    assert_response :success
    assert_equal [ -3550, "Eggs too", "Groceries" ], [ cash.reload.amount_cents, cash.note, cash.filing_label ]

    api :post, api_v1_transactions_path, { payee: "Lemonade", amount: "0" }
    assert_response :unprocessable_content
    assert_match "must be more than $0", json["error"]

    api :patch, api_v1_transaction_path(@kroger), { payee: "Not Kroger" }
    assert_response :unprocessable_content
    assert_match "Only cash", json["error"]
    api :delete, api_v1_transaction_path(@kroger)
    assert_response :unprocessable_content
    assert BankTransaction.exists?(@kroger.id)

    api :delete, api_v1_transaction_path(cash)
    assert_response :success
    assert_not BankTransaction.exists?(cash.id)
  end

  test "a transaction splits, searches by receipt item, links its refund, and keeps drafts when unfiled" do
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :success
    assert_match "Split Kroger #512 (-$123.45): Groceries: -$100; Savings: -$23.45.", json["message"]
    assert_match "sells everything", json["message"]
    assert_equal [ true, nil, "Split across 2 categories", true ],
                 [ json.dig("transaction", "split"), json.dig("transaction", "category_id"),
                   json.dig("transaction", "filed_under"), json.dig("transaction", "mixed_payee") ]
    assert_equal [ [ @groceries.id, -10_000, "Food" ], [ categories(:savings).id, -2345, nil ] ],
                 json.dig("transaction", "slices").map { |slice| [ slice["category_id"], slice["amount_cents"], slice["note"] ] }
    assert_equal [ "Oat milk", "Bread" ], json.dig("transaction", "slices", 0, "items").map { _1["name"] }
    assert_equal 450, json.dig("transaction", "slices", 0, "items", 0, "amount_cents")
    assert_equal "$4.50", json.dig("transaction", "slices", 0, "items", 0, "amount")
    original_slice_ids = @kroger.reload.slices.pluck(:id)

    api_get api_v1_transaction_path(@kroger)
    assert_response :success
    assert_equal 2, json["slices"].size
    assert json["split"]
    api_get api_v1_transactions_path, search: "oat milk"
    assert_equal [ @kroger.id ], json["transactions"].map { _1["id"] }
    api_get api_v1_transactions_path, category_id: categories(:savings).id
    assert_includes json["transactions"].map { _1["id"] }, @kroger.id

    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-kroger-refund",
                                               amount_cents: 12_345, status: "sent", counterparty_name: @kroger.payee,
                                               occurred_at: Time.current, occurred_on: Date.current)
    api :put, api_v1_transaction_splits_path(refund), split_body(refund, refund_of_id: @kroger.id)
    assert_response :success
    assert_equal @kroger.id, json.dig("transaction", "refund_of_id")
    assert_equal [ 10_000, 2345 ], json.dig("transaction", "slices").map { _1["amount_cents"] }
    assert_match "Linked as a refund", json["message"]

    api :delete, api_v1_transaction_filing_path(refund)
    assert_response :success
    assert_equal [ nil, nil, true ],
                 [ json.dig("transaction", "filed_as"), json.dig("transaction", "refund_of_id"), json.dig("transaction", "split") ]
    assert_equal [ 10_000, 2345 ], refund.reload.slices.pluck(:amount_cents)
    api_get api_v1_transactions_path, category_id: categories(:savings).id
    assert_includes json["transactions"].map { _1["id"] }, refund.id, "a draft slice still matches the category filter"

    api :delete, api_v1_transaction_filing_path(@kroger)
    assert_response :success
    assert_nil json.dig("transaction", "filed_under")
    assert json.dig("transaction", "split")
    assert_equal original_slice_ids, @kroger.reload.slices.pluck(:id)
  end

  test "bad splits are refused without replacing the old slices" do
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :success
    original = @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    bad = split_body(@kroger)
    bad[:slices][0][:amount_cents] = 10_000
    api :put, api_v1_transaction_splits_path(@kroger), bad
    assert_response :unprocessable_content
    assert_match "same sign", json["error"]
    assert_equal original, @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    bad = split_body(@kroger)
    bad[:slices][1][:amount_cents] = -2000
    api :put, api_v1_transaction_splits_path(@kroger), bad
    assert_response :unprocessable_content
    assert_match "3.45 left to place", json["error"]
    assert_equal original, @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    bad = split_body(@kroger)
    bad[:slices][1][:category_id] = categories(:joneses_payroll).id
    api :put, api_v1_transaction_splits_path(@kroger), bad
    assert_response :not_found
    assert_equal original, @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    categories(:savings).update!(archived_at: Time.current)
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :not_found
    assert_equal original, @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    api :put, api_v1_transaction_splits_path(@kroger), { slices: [ split_body(@kroger)[:slices].first ] }
    assert_response :unprocessable_content
    assert_match "at least 2", json["error"]
    api :put, api_v1_transaction_splits_path(@kroger), { slices: Array.new(31) { split_body(@kroger)[:slices].first } }
    assert_response :unprocessable_content
    assert_match "at most 30", json["error"]
    assert_equal original, @kroger.reload.slices.pluck(:category_id, :amount_cents, :note, :items)

    api :post, api_v1_transactions_path, { payee: "Market", amount: "10" }
    assert_response :created
    cash = BankTransaction.find(json.dig("transaction", "id"))
    api :put, api_v1_transaction_splits_path(cash), split_body(@kroger)
    assert_response :unprocessable_content
    assert_match "Cash can't be split", json["error"]
    assert_empty cash.reload.slices

    api :put, api_v1_transaction_splits_path(bank_transactions(:joneses_secret)), split_body(@kroger)
    assert_response :not_found
  end

  test "income and transfer filings cannot be turned into splits" do
    %w[income transfer].each_with_index do |filed_as, index|
      transaction = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking),
                                                      mercury_id: "txn-not-splittable-#{index}", amount_cents: -1000,
                                                      status: "sent", counterparty_name: "Not splittable #{index}",
                                                      occurred_at: Time.current, occurred_on: Date.current)
      api :put, api_v1_transaction_filing_path(transaction), { file_as: filed_as }
      assert_response :success
      api :put, api_v1_transaction_splits_path(transaction), split_body(@kroger)
      assert_response :unprocessable_content
      assert_equal filed_as, transaction.reload.filed_as
      assert_empty transaction.slices
    end
  end

  test "refunds must be positive and link to a bank purchase on this budget" do
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-small-refund",
                                               amount_cents: 12_344, status: "sent", counterparty_name: @kroger.payee,
                                               occurred_at: Time.current, occurred_on: Date.current)
    api :put, api_v1_transaction_splits_path(refund), split_body(refund, refund_of_id: @kroger.id)
    assert_response :success
    assert_equal @kroger.id, refund.reload.refund_of_id

    api :put, api_v1_transaction_splits_path(refund), split_body(refund, refund_of_id: bank_transactions(:joneses_secret).id)
    assert_response :not_found
    assert_equal @kroger.id, refund.reload.refund_of_id

    negative_refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-negative-refund",
                                                        amount_cents: -12_345, status: "sent", counterparty_name: @kroger.payee,
                                                        occurred_at: Time.current, occurred_on: Date.current)
    api :put, api_v1_transaction_splits_path(negative_refund), split_body(negative_refund, refund_of_id: @kroger.id)
    assert_response :unprocessable_content
    assert_match "refund must be positive", json["error"]
    assert_nil negative_refund.reload.refund_of_id
  end

  test "a partial refund can link to its purchase and only covers the returned amount" do
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-partial-refund",
                                               amount_cents: 5000, status: "sent", counterparty_name: @kroger.payee,
                                               occurred_at: Time.current, occurred_on: Date.current)
    api :put, api_v1_transaction_splits_path(refund), {
      slices: [ { category_id: @groceries.id, amount_cents: 2000, note: "Oat milk returned" },
                { category_id: categories(:savings).id, amount_cents: 3000 } ],
      refund_of_id: @kroger.id
    }
    assert_response :success
    assert_equal @kroger.id, json.dig("transaction", "refund_of_id")
    assert_equal [ 2000, 3000 ], json.dig("transaction", "slices").map { _1["amount_cents"] }
    assert_equal 5000, refund.reload.slices.sum(&:amount_cents)
    assert_not_equal @kroger.amount_cents, -refund.amount_cents
  end

  test "a transaction a batch's own rule files first ends up where its own item says, once" do
    first, second = %w[one two].map do |id|
      @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-same-#{id}", counterparty_name: "Same shop",
                                        amount_cents: -1_000, status: "sent", occurred_at: Time.current, occurred_on: Date.current)
    end
    api :post, api_v1_filings_path, { filings: [ { transaction_id: first.id, file_as: "category", category_id: @groceries.id, remember: true },
                                                 { transaction_id: second.id, file_as: "category", category_id: categories(:savings).id } ] }
    assert_response :success
    assert_equal [ [ categories(:savings).id, -1_000 ] ], second.reload.slices.pluck(:category_id, :amount_cents)
  end

  test "a batch filing leaves other transactions' splits alone and ignores mixed-payee rules" do
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :success
    original = @kroger.reload.slices.pluck(:id, :amount_cents)
    rent = bank_transactions(:rent_paid)

    api :post, api_v1_filings_path, { filings: [ { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id, remember: true },
                                                 { transaction_id: rent.id, file_as: "unsorted" } ] }
    assert_response :success
    assert_match "mixed-payee rule was ignored", json["message"]
    assert_not @budget.filing_rules.exists?(match: @kroger.match_key)
    assert_nil rent.reload.filed_as

    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :success
    original = @kroger.reload.slices.pluck(:id, :amount_cents)
    other = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-batch-other",
                                              amount_cents: -500, status: "sent", counterparty_name: "Other",
                                              occurred_at: Time.current, occurred_on: Date.current)
    api :post, api_v1_filings_path, { filings: [ { transaction_id: other.id, file_as: "category", category_id: @groceries.id } ] }
    assert_response :success
    assert_equal original, @kroger.reload.slices.pluck(:id, :amount_cents)
    assert_equal 2, @kroger.slices.size
  end

  test "mixed payees can be listed, marked, protect against rules, and forgotten within the budget" do
    api :post, api_v1_mixed_payees_path, { transaction_id: @kroger.id }
    assert_response :created
    marker_id = json.dig("mixed_payee", "id")
    assert_equal "kroger", json.dig("mixed_payee", "payee")
    assert_equal "Hermes", json.dig("mixed_payee", "made_by")
    api_get api_v1_transaction_path(@kroger)
    assert json["mixed_payee"]

    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category", category_id: @groceries.id, remember: true }
    assert_response :success
    assert_match "No rule was made", json["message"]
    assert_not @budget.filing_rules.exists?(match: "kroger")
    api_get api_v1_rules_path
    assert_equal [ marker_id ], json["mixed_payees"].map { _1["id"] }
    assert_equal [], json["rules"]

    api :delete, api_v1_mixed_payee_path(marker_id)
    assert_response :success
    api_get api_v1_transaction_path(@kroger)
    assert_not json["mixed_payee"]
    api :put, api_v1_transaction_filing_path(@kroger), { file_as: "category", category_id: @groceries.id, remember: true }
    assert_response :success
    assert @budget.filing_rules.exists?(match: "kroger")

    foreign = budgets(:joneses).mixed_payees.create!(match: "kroger")
    api :delete, api_v1_mixed_payee_path(foreign)
    assert_response :not_found
    assert MixedPayee.exists?(foreign.id)
    api :post, api_v1_mixed_payees_path, { transaction_id: bank_transactions(:joneses_secret).id }
    assert_response :not_found
  end

  test "splitting removes an old rule and a read-only key cannot split" do
    @budget.filing_rules.create!(match: @kroger.match_key, filed_as: "category", category: @groceries, created_by: @member)
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger)
    assert_response :success
    assert_not @budget.filing_rules.exists?(match: @kroger.match_key)
    assert @budget.mixed_payees.exists?(match: @kroger.match_key)

    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    api :put, api_v1_transaction_splits_path(@kroger), split_body(@kroger), key: reader
    assert_response :forbidden
  end

  # ----- The plan -----

  test "categories are added, changed, ordered and removed with the plan's own rules" do
    pushes = []
    original = Notifier.method(:notify)
    Notifier.define_singleton_method(:notify) { |user, **note| pushes << [ user, note[:title] ] }
    begin
      api :post, api_v1_categories_path, { name: "Haircuts", amount: "$60" }
    ensure
      Notifier.define_singleton_method(:notify, original)
    end
    assert_equal [ [ users(:admin), "Hermes added Haircuts to the plan" ] ], pushes, "the others hear, by the agent's name"
    assert_response :created
    assert_equal "Added Haircuts: $60 a month.", json["message"]
    haircuts = Category.find(json.dig("category", "id"))

    api :post, api_v1_categories_path, { name: "Car insurance", plan_type: "bill", amount_cents: 90_000, every_months: 6,
                                         due_month: (Date.current >> 3).strftime("%Y-%m"), must_pay: true }
    assert_response :created
    assert_equal "$900 every 6 months", json.dig("category", "plan")
    assert json.dig("category", "carry_over")

    api :post, api_v1_categories_path, { name: "Giving", plan_type: "percent", percent: 10 }
    assert_equal 10.0, json.dig("category", "percent")

    api :post, api_v1_categories_path, { name: "groceries", amount: "10" }
    assert_response :unprocessable_content
    assert_match "already a category", json["error"]
    api :post, api_v1_categories_path, { name: "Taxes", plan_type: "bill", amount: "500" }
    assert_response :unprocessable_content
    api :post, api_v1_categories_path, { name: "Nothing" }
    assert_response :unprocessable_content
    assert_match "Send amount", json["error"]

    api :patch, api_v1_category_path(haircuts), { carry_over: true }
    assert_response :success
    assert_equal [ "Haircuts", 6000, true ], [ haircuts.reload.name, haircuts.amount_cents, haircuts.carry_over? ]

    ids = @budget.categories.reload.map(&:id).reverse
    api :put, order_api_v1_categories_path, { ids: ids }
    assert_equal ids, json["categories"].map { _1["id"] }

    api :delete, api_v1_category_path(haircuts)
    assert_response :success
    assert_not Category.exists?(haircuts.id)
    api :delete, api_v1_category_path(categories(:rent)) # money was filed under it: archived
    assert categories(:rent).reload.archived_at
  end

  test "income is added, changed and removed" do
    api :post, api_v1_income_sources_path, { name: "Side gig", amount: "1,000", frequency: "varies", plans_on: "amount" }
    assert_response :created
    assert_match "it varies, counting on $1,000 a month", json["message"]
    gig = IncomeSource.find(json.dig("income_source", "id"))

    api :patch, api_v1_income_source_path(gig), { frequency: "biweekly" }
    assert_equal [ "biweekly", 100_000 ], [ gig.reload.frequency, gig.amount_cents ]
    assert_match "about $2,166.67 a month", json["message"]

    api :patch, api_v1_income_source_path(gig), { frequency: "fortnightly" }
    assert_response :unprocessable_content
    api :post, api_v1_income_sources_path, { name: "Mystery", amount: "lots" }
    assert_response :unprocessable_content

    api :delete, api_v1_income_source_path(gig)
    assert_not IncomeSource.exists?(gig.id)
  end

  test "rules are listed and forgotten" do
    rule = @budget.filing_rules.create!(match: "kroger", filed_as: "category", category: @groceries, created_by: @member)
    api_get api_v1_rules_path
    assert_equal [ { "id" => rule.id, "payee" => "kroger", "filed_as" => "category", "category_id" => @groceries.id, "income_from" => nil,
                     "files_under" => "Groceries", "made_by" => "Member" } ], json["rules"] # a rule a person made
    api :delete, api_v1_rule_path(rule)
    assert_not FilingRule.exists?(rule.id)
  end

  test "accounts can be left out of the budget, and a refresh started" do
    account = bank_accounts(:smiths_checking)
    api :patch, api_v1_account_path(account), { included: false }
    assert_response :success
    assert_not account.reload.included?
    assert_match "no longer counts", json["message"]

    assert_enqueued_with(job: BankRefreshJob) do
      api :post, api_v1_refresh_path
    end
    assert_response :accepted
  end
end
