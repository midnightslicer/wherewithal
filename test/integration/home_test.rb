require "test_helper"

class HomeTest < ActionDispatch::IntegrationTest
  test "the home page renders in the Hearth shell and stays out of search engines" do
    get root_path
    assert_response :success
    assert_select "nav.nav .nav-brand", text: /Wherewithal/
    assert_select "meta[name=robots][content='noindex, nofollow']"
    assert_select "meta[name=referrer][content=same-origin]"
  end
end
