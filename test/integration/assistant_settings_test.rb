require "test_helper"

class AssistantSettingsTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:member) }

  test "each budget brings its own AI; the key is saved but never shown again" do
    get assistant_path
    assert_response :success
    assert_select "form[action='#{messages_assistant_path}']", 0 # off until it's set up

    patch assistant_path, params: { budget: { assistant_base_url: "https://openrouter.ai/api/v1", assistant_model: "some/model",
                                              assistant_api_key: "sk-secret-123", assistant_enabled: "1" } }
    assert_redirected_to assistant_path
    budget = budgets(:smiths).reload
    assert_equal [ "some/model", "sk-secret-123", true ], [ budget.assistant_model, budget.assistant_api_key, budget.assistant_enabled ]
    assert_not_equal "sk-secret-123", Budget.connection.select_value("SELECT assistant_api_key FROM budgets WHERE id = #{budget.id}")

    get assistant_path
    assert_no_match "sk-secret-123", response.body
    assert_select "form[action='#{messages_assistant_path}']"

    # A blank key keeps it; the checkbox removes it.
    patch assistant_path, params: { budget: { assistant_model: "other/model", assistant_api_key: "" } }
    assert_equal "sk-secret-123", budgets(:smiths).reload.assistant_api_key
    patch assistant_path, params: { budget: { clear_key: "1" } }
    assert_nil budgets(:smiths).reload.assistant_api_key
  end

  test "it can't be turned on without a model" do
    patch assistant_path, params: { budget: { assistant_enabled: "1" } }
    assert_not budgets(:smiths).reload.assistant_enabled?
  end

  test "sending a message queues the reply" do
    budgets(:smiths).update!(assistant_model: "some/model", assistant_enabled: true)
    assert_enqueued_with(job: AssistantReplyJob) do
      post messages_assistant_path, params: { text: "How are we doing?" }
    end
    assert_equal "How are we doing?", budgets(:smiths).assistant_messages.last.typed_text
  end

  test "messaging while it's off goes to the settings" do
    post messages_assistant_path, params: { text: "Hi" }
    assert_redirected_to assistant_path(anchor: "settings")
  end
end
