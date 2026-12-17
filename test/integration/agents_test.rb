require "test_helper"

# The Agents page: keys for people's own agents, and the skill to download.
class AgentsTest < ActionDispatch::IntegrationTest
  setup do
    @budget = budgets(:smiths)
    sign_in users(:member)
  end

  test "a key is shown once, works on the API, and can be turned off" do
    get agents_path
    assert_response :success
    assert_select "h2", "No agents yet"

    post api_keys_path, params: { api_key: { name: "Hermes", can_change: "1" } }
    assert_redirected_to agents_path(anchor: "new-key")
    follow_redirect!
    token = css_select("#new-key input").first["value"]
    assert_match(/\Aww_[A-Za-z0-9]{40}\z/, token)
    # The message to paste has everything an agent needs to set itself up.
    message = css_select("#new-key textarea").first.text
    assert_match "Key: #{token}", message
    assert_match "GET http://www.example.com/api/v1/skill", message
    key = @budget.api_keys.sole
    assert_equal [ users(:member), "Hermes", true ], [ key.user, key.name, key.can_change? ]
    assert_not_equal token, key.token_digest
    assert_no_match token, ApiKey.connection.select_all("SELECT * FROM api_keys").to_a.to_s

    get agents_path
    assert_select "#new-key", 0
    assert_select "##{ActionView::RecordIdentifier.dom_id(key)}", text: /Hermes.*Yours.*Reads and changes/m

    get api_v1_root_path, headers: { "Authorization" => "Bearer #{token}" }
    assert_response :success

    delete api_key_path(key)
    assert_redirected_to agents_path
    get api_v1_root_path, headers: { "Authorization" => "Bearer #{token}" }
    assert_response :unauthorized
  end

  test "anyone on the budget can turn off anyone's key; other budgets' keys are 404s" do
    theirs = @budget.api_keys.create!(user: users(:admin), name: "Admin's bot")
    get agents_path
    assert_select ".item-card", text: /Admin's bot.*Admin's/m
    delete api_key_path(theirs)
    assert_not ApiKey.exists?(theirs.id)

    joneses = budgets(:joneses).api_keys.create!(user: users(:outsider), name: "Jones bot")
    delete api_key_path(joneses)
    assert_response :not_found
    assert ApiKey.exists?(joneses.id)
  end

  test "a key needs a name of its own on the budget" do
    post api_keys_path, params: { api_key: { name: " " } }
    assert_redirected_to agents_path
    assert_match "No key was made", flash[:alert]
    assert_equal 0, @budget.api_keys.count

    @budget.api_keys.create!(user: users(:admin), name: "Hermes")
    post api_keys_path, params: { api_key: { name: "hermes" } }
    assert_match "already an agent on The Smiths", flash[:alert]
    budgets(:joneses).api_keys.create!(user: users(:outsider), name: "Juno")
    post api_keys_path, params: { api_key: { name: "Juno" } } # another budget's names don't matter
    assert_equal "Juno", @budget.api_keys.newest_first.first.name
  end

  test "the skill downloads as a zip written for this server, with no key in it" do
    @budget.api_keys.create!(user: users(:member), name: "Claude")
    get agent_skill_path
    assert_response :success
    assert_equal "application/zip", response.media_type
    files = {}
    Zip::InputStream.open(StringIO.new(response.body)) do |zip|
      while (entry = zip.get_next_entry)
        files[entry.name] = zip.read
      end
    end
    assert_equal [ "wherewithal/SKILL.md", "wherewithal/reference/api.md" ], files.keys
    skill = files["wherewithal/SKILL.md"]
    assert_match(/\A---\nname: wherewithal\ndescription: .+\n---\n/, skill)
    assert_operator skill[/^description: (.*)$/, 1].length, :<=, 1024
    assert_match "http://www.example.com/api/v1", skill
    assert_match "PUT /transactions/{id}/filing", files["wherewithal/reference/api.md"]
    assert_match "PUT /transactions/{id}/splits", files["wherewithal/reference/api.md"]
    assert_match "POST /mixed_payees", files["wherewithal/reference/api.md"]
    assert_match "mixed_payees", skill
    assert_match "receipt", files["wherewithal/reference/api.md"]
    assert_match "refund_of_id", files["wherewithal/reference/api.md"]
    assert_no_match(/ww_[A-Za-z0-9]{40}/, files.values.join)
  end
end
