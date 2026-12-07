require "test_helper"
require "turbo/broadcastable/test_helper"

class ProfileTest < ActionDispatch::IntegrationTest
  include Turbo::Broadcastable::TestHelper

  setup do
    @member = users(:member) # color #22c55e, a palette colour
    @smiths = budgets(:smiths)
    sign_in @member
  end

  # Regression: the custom box used to post user[color] too, prefilled with
  # the old colour, and as the later field it overrode the chosen swatch.
  test "only the swatches post user[color]; the custom box starts empty" do
    get account_root_path
    assert_response :success
    assert_select "input[name='user[color]']:not([type=radio])", count: 0
    assert_select "input[name='user[color]'][type=radio][checked][value='#22c55e']"
    assert_select "input[name='user[custom_color]']:not([value])"
  end

  test "the app takes its accent from the signed-in person's colour" do
    get account_root_path
    theme = ColorTheme.for("#22c55e")
    assert_select "style#theme-tokens", text: /--accent:#{theme.light["--accent"]}.*prefers-color-scheme: dark.*--accent:#{theme.dark["--accent"]}/
    assert_select "meta[name=theme-color][content='#{theme.surface(:dark)}']"

    @member.update!(color: "#ec4899")
    get account_root_path
    assert_select "style#theme-tokens", text: /--accent:#{ColorTheme.for("#ec4899").light["--accent"]}/
  end

  test "signed-out pages keep the default colours" do
    sign_out @member
    get new_user_session_path
    assert_select "style#theme-tokens", count: 0
  end

  test "a swatch sets the colour, and a custom colour wins over it" do
    { [ "#ec4899", "" ] => "#ec4899", [ "#22c55e", "123ABC" ] => "#123abc" }.each do |(color, custom), expected|
      patch account_profile_path, params: profile_params(color: color, custom_color: custom)
      assert_redirected_to account_root_path
      assert_equal expected, @member.reload.color
    end
  end

  test "a custom colour off the palette is shown in the custom box" do
    @member.update!(color: "#123abc")
    get account_root_path
    assert_select "details.custom-color[open] input[name='user[custom_color]'][value='#123abc']"
    assert_select "input[name='user[color]'][checked]", count: 0
  end

  test "first name shows almost everywhere; the last name is optional and shows where people need telling apart" do
    get account_root_path
    assert_select "input#user_first_name[required][autocomplete=given-name]"
    assert_select "input#user_last_name[autocomplete=family-name]:not([required])"

    patch account_profile_path, params: profile_params(first_name: "  Jo ", last_name: "Rivera")
    user = users(:member).reload
    assert_equal [ "Jo", "Rivera", "Jo", "Jo Rivera" ], [ user.first_name, user.last_name, user.display_name, user.full_name ]
    get budget_path
    assert_select ".item-name", /Jo Rivera/
    assert_select ".nav-avatar", "JR"

    patch account_profile_path, params: profile_params(first_name: "Jo", last_name: " ")
    assert_nil users(:member).reload.last_name
    assert_equal "Jo", users(:member).full_name
  end

  test "the time zone menu names zones without the GMT offset, so it fits a phone" do
    get budget_path
    assert_select "select#budget_time_zone" do
      assert_select "option[value='']", "Not set"
      assert_select "option[selected][value=?]", "Central Time (US & Canada)", text: "Central Time (US & Canada)"
      assert_select "option[value=?]", "London", text: "London"
      assert_select "option", text: /GMT/, count: 0
    end
  end

  test "saving the profile refreshes the budget's pages for the others" do
    assert_turbo_stream_broadcasts [ @smiths, :members ] do
      perform_enqueued_jobs { patch account_profile_path, params: profile_params(color: "#ec4899", custom_color: "") }
    end
  end

  test "uploading a photo shows it on the budget page" do
    patch account_profile_path, params: profile_params(avatar: fixture_file_upload("avatar.png", "image/png"))
    assert_redirected_to account_root_path
    assert @member.reload.avatar.attached?

    get budget_path
    assert_select ".person-avatar img[src*='/rails/active_storage/']"
  end

  test "a file that isn't a picture is refused, whatever it claims to be" do
    fake = Rack::Test::UploadedFile.new(StringIO.new("<svg onload=alert(1)>"), "image/png", original_filename: "x.png")
    patch account_profile_path, params: profile_params(avatar: fake)
    assert_response :unprocessable_content
    assert_match "Photo must be a JPEG, PNG or WebP image", response.body
    assert_not @member.reload.avatar.attached?
  end

  test "a photo can be removed" do
    @member.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png", content_type: "image/png")
    patch account_profile_path, params: profile_params(remove_avatar: "1")
    assert_not @member.reload.avatar.attached?
  end

  private

  def profile_params(**user)
    { user: { first_name: @member.first_name }.merge(user) }
  end
end
