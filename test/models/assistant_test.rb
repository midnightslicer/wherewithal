require "test_helper"

class AssistantTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  setup do
    @budget = budgets(:smiths)
    @budget.update!(assistant_base_url: "https://ai.example.test/v1", assistant_api_key: "sk-test", assistant_model: "some/model", assistant_enabled: true)
    @user = users(:member)
  end

  test "the assistant's address can't reach the cloud metadata service" do
    [ "169.254.169.254", "[fe80::1]", "0.0.0.0", "[::ffff:169.254.169.254]" ].each do |host|
      assert_raises(Assistant::Error, host) { Assistant::ChatCompletions.permitted_address(host.delete("[]")) }
    end
    assert_equal "127.0.0.1", Assistant::ChatCompletions.permitted_address("127.0.0.1") # Ollama on the same machine
    assert_equal "192.168.1.20", Assistant::ChatCompletions.permitted_address("192.168.1.20")
  end

  test "it's only there once the budget has a model and has turned it on" do
    assert Assistant.available_for?(@budget)
    assert_not Assistant.available_for?(budgets(:joneses))
    @budget.update!(assistant_enabled: false)
    assert_not Assistant.available_for?(@budget)
  end

  test "a conversation: the model calls a tool, the app does it, the model answers" do
    kroger = bank_transactions(:kroger)
    fake = FakeChatCompletions.new(
      FakeChatCompletions.tool_call("call_1", "file_transaction", transaction_id: kroger.id, file_as: "category", category_id: categories(:groceries).id),
      FakeChatCompletions.text("Done: Kroger is under Groceries.")
    )
    chat = Assistant::Chat.new(@budget, @user)
    chat.ask!("File the Kroger one as groceries")
    fake.install { chat.answer! }

    first = fake.requests.first
    assert_equal "https://ai.example.test/v1/chat/completions", first[:uri].to_s
    assert_equal "Bearer sk-test", first[:authorization]
    assert_equal "some/model", first[:body]["model"]
    assert_equal "system", first[:body]["messages"].first["role"]
    assert_includes first[:body]["tools"].map { _1.dig("function", "name") }, "file_transaction"

    second = fake.requests.second[:body]["messages"]
    assert_equal [ "system", "user", "assistant", "tool" ], second.map { _1["role"] }
    assert_equal "call_1", second.last["tool_call_id"]

    assert_equal categories(:groceries), kroger.reload.category
    assert_equal "assistant", kroger.filed_via
    messages = chat.messages.to_a
    assert_equal %w[user assistant tool assistant], messages.map(&:role)
    assert_equal "Filed Kroger #512 (-$123.45) under Groceries.", messages.third.done_note
    assert_equal "Done: Kroger is under Groceries.", messages.last.reply_text
  end

  test "a tool that can't be done goes back to the model as an error" do
    fake = FakeChatCompletions.new(
      FakeChatCompletions.tool_call("call_1", "remove_category", category_id: categories(:joneses_payroll).id),
      FakeChatCompletions.text("I couldn't find that one.")
    )
    chat = Assistant::Chat.new(@budget, @user)
    chat.ask!("Remove payroll")
    fake.install { chat.answer! }
    assert_match "No category", fake.requests.second[:body]["messages"].last["content"]
    assert Category.exists?(categories(:joneses_payroll).id)
  end

  test "a provider error is said in the conversation and isn't sent back next time" do
    chat = Assistant::Chat.new(@budget, @user)
    chat.ask!("Hello?")
    FakeChatCompletions.new([ 401, { error: { message: "bad key" } }.to_json ]).install { chat.answer! }
    last = chat.messages.last
    assert last.failed?
    assert_match "key was turned down", last.reply_text
    assert_not chat.waiting?
    assert_equal({ "role" => "assistant", "content" => last.reply_text }, last.to_api)
  end

  test "the toolbox changes the plan the same way the pages do" do
    toolbox = Assistant::Toolbox.new(@budget, user: @user)
    result = toolbox.call("save_category", "name" => "Fun money", "plan_type" => "percent", "percent" => 5)
    assert_equal "Added Fun money: 5.0% of income.", result[:done]
    assert_raises(Assistant::Toolbox::Refused) { toolbox.call("save_category", "name" => "Rent", "plan_type" => "amount", "amount" => "100") }
    assert_raises(Assistant::Toolbox::Refused) { toolbox.call("save_income", "name" => "Check", "amount" => "lots", "frequency" => "weekly") }
    toolbox.call("save_income", "name" => "Side gig", "amount" => "$400", "frequency" => "monthly")
    assert_equal 340_000, @budget.plan(Date.current).income_planned_cents
  end

  test "sorting the tray files only with the file tool" do
    fake = FakeChatCompletions.new(
      FakeChatCompletions.tool_call("c1", "remove_category", category_id: categories(:rent).id),
      FakeChatCompletions.tool_call("c2", "file_transaction", transaction_id: bank_transactions(:kroger).id, file_as: "category",
                                                               category_id: categories(:groceries).id, remember: false),
      FakeChatCompletions.text("Filed one.")
    )
    filed = fake.install { Assistant::Sorter.new(@budget).call }
    assert_equal [ "file_transaction" ], fake.requests.first[:body]["tools"].map { _1.dig("function", "name") }
    assert Category.exists?(categories(:rent).id)
    assert_equal 1, filed.size
    assert_equal categories(:groceries), bank_transactions(:kroger).reload.category
  end

  test "after a refresh it sorts on its own and tells everyone what it filed" do
    @budget.update!(assistant_sorts_new: true)
    users(:admin).push_subscriptions.create!(endpoint: "https://fcm.googleapis.com/fcm/send/a", **push_keys)
    fake = FakeChatCompletions.new(
      FakeChatCompletions.tool_call("c1", "file_transaction", transaction_id: bank_transactions(:kroger).id, file_as: "category",
                                                               category_id: categories(:groceries).id),
      FakeChatCompletions.text("Done.")
    )
    fake.install { AssistantSortJob.perform_now(@budget.id) }
    assert_equal "assistant", bank_transactions(:kroger).reload.filed_via
    push = enqueued_jobs.find { _1["job_class"] == "SendPushJob" }
    assert_match "The assistant filed 1 new transaction", JSON.parse(push["arguments"].second)["body"]
  end
end
