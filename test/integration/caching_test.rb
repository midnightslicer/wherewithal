require "test_helper"

# What may be kept, by whom. It's private money: a page, the API's answers and
# downloads are never for a shared cache (a CDN in front of the server), and
# nothing of someone's stays in the browser once they've signed out.
class CachingTest < ActionDispatch::IntegrationTest
  setup { @member = users(:member) }

  test "nothing about the budget may be kept by a shared cache" do
    key = budgets(:smiths).api_keys.create!(user: @member, name: "Hermes")
    %w[/api/v1 /api/v1/transactions /api/v1/months/current].each do |path|
      get path, headers: { "Authorization" => "Bearer #{key.token}" }
      assert_private path
    end

    sign_in @member
    %W[/ /plan /activity /activity/spreadsheet /activity/spreadsheet/download?from=#{Date.current - 30}&to=#{Date.current} /rules /banks /budget /agents /account /account/notifications].each do |path|
      get path
      assert_private path
    end
  end

  def assert_private(path)
    assert_response :success, path
    assert_no_match(/public|s-maxage/, response.headers["Cache-Control"].to_s, path)
  end

  test "a photo is kept by the browser for good, never by a shared cache, and only for people signed in" do
    @member.avatar.attach(io: file_fixture("avatar.png").open, filename: "avatar.png", content_type: "image/png")
    sign_in @member
    get budget_path
    path = css_select(".person-avatar img[src^='/photos/']").first["src"]
    get budget_path
    assert_select ".person-avatar img[src=?]", path # the same address every time, or nothing is kept

    get path
    assert_response :success
    assert_equal "image/png", response.media_type
    assert_equal file_fixture("avatar.png").binread, response.body
    cache_control = response.headers["Cache-Control"]
    assert_includes cache_control, "private"
    assert_includes cache_control, "immutable"
    assert_no_match(/public/, cache_control)

    get path.sub("--", "--0")
    assert_response :not_found
    @member.avatar.blob.service.delete(@member.avatar.blob.key)
    get path # its file gone from the disk
    assert_response :not_found
    assert_no_match(/immutable/, response.headers["Cache-Control"])

    sign_out @member
    get path
    assert_redirected_to new_user_session_path
    assert_no_match(/public|immutable/, response.headers["Cache-Control"])
  end

  test "only pictures are served as photos" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("<script>"), filename: "x.html", content_type: "text/html", identify: false)
    sign_in @member
    get photo_path(blob.signed_id)
    assert_response :not_found
  end

  test "signing out empties the browser's cache" do
    sign_in @member
    delete destroy_user_session_path
    assert_equal '"cache"', response.headers["Clear-Site-Data"]
  end
end
