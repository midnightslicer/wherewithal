require "test_helper"

# The MCP server at /mcp: same ww_… keys as the API, tools instead of
# routes. Driven here as JSON-RPC, the way a client speaks to it.
class McpTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @budget = budgets(:smiths)
    @member = users(:member)
    @key = @budget.api_keys.create!(user: @member, name: "Hermes")
    @kroger = bank_transactions(:kroger)
    @groceries = categories(:groceries)
  end

  def rpc(method, params = {}, key: @key, id: 1)
    headers = { "Content-Type" => "application/json", "Accept" => "application/json" }
    headers["Authorization"] = "Bearer #{key.token}" if key
    post mcp_path, params: { jsonrpc: "2.0", id: id, method: method, params: params }.to_json, headers: headers
    assert_response :success, response.body
    JSON.parse(response.body)
  end

  def call_tool(name, arguments, key: @key)
    result = rpc("tools/call", { name: name, arguments: arguments }, key: key)["result"]
    assert_not result["isError"], result["content"]&.dig(0, "text")
    result
  end

  test "no key and a bad key are refused" do
    post mcp_path, params: { jsonrpc: "2.0", id: 1, method: "initialize", params: {} }.to_json,
          headers: { "Content-Type" => "application/json" }
    assert_response :unauthorized

    post mcp_path, params: { jsonrpc: "2.0", id: 1, method: "initialize", params: {} }.to_json,
          headers: { "Content-Type" => "application/json", "Authorization" => "Bearer ww_#{'x' * 40}" }
    assert_response :unauthorized
  end

  test "tools/list names the tools" do
    names = rpc("tools/list")["result"]["tools"].map { _1["name"] }
    assert_includes names, "get_budget"
    assert_includes names, "get_month"
    assert_includes names, "list_unsorted"
    assert_includes names, "file_transaction"
    assert_includes names, "add_cash"
    assert_includes names, "split_transaction"
    assert_includes names, "add_category"
    assert_includes names, "set_month_income"
    assert_includes names, "refresh_banks"
  end

  test "get_budget and get_month answer for the key's budget" do
    budget = call_tool("get_budget", {})["structuredContent"]
    assert_equal "The Smiths", budget.dig("budget", "name")
    assert_equal "Hermes", budget.dig("key", "name")
    assert_includes budget["categories"].map { _1["name"] }, "Groceries"

    month = call_tool("get_month", { month: "current" })["structuredContent"]
    assert_equal Date.current.strftime("%Y-%m"), month["month"]
    assert month["categories"].any? { _1["name"] == "Groceries" }
  end

  test "list_unsorted and file_transaction sort the tray" do
    assert_includes call_tool("list_unsorted", {})["structuredContent"]["transactions"].map { _1["id"] }, @kroger.id

    filed = call_tool("file_transaction", { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id })
    assert_match "Groceries", filed["content"][0]["text"]
    assert_equal "category", @kroger.reload.filed_as
    assert_equal @groceries.id, @kroger.single_category.id
  end

  test "a read-only key reads but can't file" do
    reader = @budget.api_keys.create!(user: @member, name: "Reader", can_change: false)
    assert call_tool("get_budget", {}, key: reader)

    result = rpc("tools/call", { name: "file_transaction",
                                 arguments: { transaction_id: @kroger.id, file_as: "category", category_id: @groceries.id } },
                 key: reader)["result"]
    assert result["isError"]
    assert_match "only read", result["content"][0]["text"]
    assert_nil @kroger.reload.filed_as
  end

  test "add_category and set_month_income change the plan" do
    added = call_tool("add_category", { name: "Haircuts", amount_cents: 40_00 })["structuredContent"]
    assert_equal "Haircuts", added["category"]["name"]
    assert @budget.categories.exists?(name: "Haircuts")

    set = call_tool("set_month_income", { month: "current", amount_cents: 500_00 })["structuredContent"]
    assert_equal 500_00, set.dig("income", "planned_cents")
  end

  test "add_cash files cash at once" do
    added = call_tool("add_cash", { payee: "Farmers market", amount: "12.50", direction: "out",
                                    file_as: "category", category_id: @groceries.id })["structuredContent"]
    assert_equal(-1250, added["transaction"]["amount_cents"])
    assert_equal @groceries.id, added["transaction"]["category_id"]
  end

  test "the skill is a resource" do
    resources = rpc("resources/list")["result"]["resources"]
    assert_includes resources.map { _1["uri"] }, "skill://wherewithal/SKILL.md"

    read = rpc("resources/read", { uri: "skill://wherewithal/SKILL.md" })["result"]
    assert_match "Wherewithal", read["contents"][0]["text"]
  end
end
