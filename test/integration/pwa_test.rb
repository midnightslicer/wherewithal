require "test_helper"

class PwaTest < ActionDispatch::IntegrationTest
  test "the manifest is served signed out, uncached, with what an install needs" do
    get pwa_manifest_path
    assert_response :success
    assert_equal "/manifest.webmanifest", pwa_manifest_path
    assert_equal "application/manifest+json", response.media_type
    assert_equal "no-store", response.headers["Cache-Control"] # varies with who asks

    manifest = JSON.parse(response.body)
    %w[id name short_name description start_url scope display theme_color background_color icons].each do |key|
      assert manifest[key].present?, "manifest is missing #{key}"
    end
    assert_equal "standalone", manifest["display"]
    assert_equal "/", manifest["scope"]
    assert manifest["start_url"].start_with?("/")
    assert_operator manifest["short_name"].length, :<=, PwaController::SHORT_NAME_MAX

    icons = manifest["icons"].index_by { |icon| [ icon["sizes"], icon["purpose"] ] }
    assert icons[[ "192x192", "any" ]]
    assert icons[[ "512x512", "any" ]]
    assert icons[[ "512x512", "maskable" ]]
    manifest["icons"].each { |icon| assert Rails.public_path.join(icon["src"].delete_prefix("/")).file?, "#{icon['src']} is missing" }
  end

  test "the manifest's colours, which Android paints the system bars in, follow your theme and dark mode" do
    get pwa_manifest_path
    assert_equal PwaController::THEME_COLORS[:light], JSON.parse(response.body)["theme_color"]

    cookies[:scheme] = "dark"
    get pwa_manifest_path
    manifest = JSON.parse(response.body)
    assert_equal PwaController::THEME_COLORS[:dark], manifest["theme_color"]
    assert_equal PwaController::BACKGROUND_COLORS[:dark], manifest["background_color"]

    user = users(:member)
    sign_in user
    get pwa_manifest_path
    theme = ColorTheme.for(user.color)
    manifest = JSON.parse(response.body)
    assert_equal theme.surface(:dark), manifest["theme_color"]
    assert_equal theme.dark["--bg"], manifest["background_color"]
  end

  test "the manifest names the board" do
    Setting.set("app_name", "The O'Brien family")
    get pwa_manifest_path
    manifest = JSON.parse(response.body)
    assert_equal "The O'Brien family", manifest["name"]
    assert_equal "The O'Brien", manifest["short_name"]
  end

  test "short names fit under an iPhone icon" do
    assert_equal "Home", PwaController.short_name("Home")
    assert_equal "OurOwnPlace", PwaController.short_name("Our Own Place")
    assert_equal "Grandma's", PwaController.short_name("Grandma's lake house board")
    assert_equal "The O'Briens", PwaController.short_name("The O'Briens")
    assert_equal "Supercalifra", PwaController.short_name("Supercalifragilistic")
  end

  test "the service worker is served signed out, uncached, as JavaScript, with a version" do
    get pwa_service_worker_path
    assert_response :success
    assert_equal "/service-worker.js", pwa_service_worker_path
    assert_equal "text/javascript", response.media_type
    assert_equal "no-cache", response.headers["Cache-Control"]
    assert_match(/const VERSION = "\h{12}"/, response.body)
    assert_includes response.body, "/offline.html"
  end

  test "the service worker keeps the app's own scripts and styles, and nothing with money on it" do
    get pwa_service_worker_path
    pattern = response.body[%r{^const ASSET = /(.+)/$}, 1]
    kept = Regexp.new(pattern.gsub("\\/", "/"))
    %w[/assets/hearth-b4000e15.css /assets/application-4b3bd749.js /assets/chunk-KFBVAPLI.digested.js].each { |path| assert_match kept, path }
    [ "/", "/activity", "/activity.csv", "/api/v1/transactions", "/photos/abc-12345678", "/assets/hearth.css", "/assets/color-something.js" ].each do |path|
      assert_no_match kept, path
    end
  end

  test "both are served before setup, past the first-run gate" do
    [ BankTransaction, FilingRule, Category, IncomeSource, BankAccount, MercuryConnection, BudgetMembership ].each(&:delete_all)
    Invitation.delete_all
    User.delete_all
    get pwa_manifest_path
    assert_response :success
    get pwa_service_worker_path
    assert_response :success
  end

  test "the offline page and every icon exist" do
    %w[offline.html icon.svg icon.png icon-192.png icon-512.png icon-maskable-512.png apple-touch-icon.png badge-96.png].each do |file|
      assert Rails.public_path.join(file).file?, "public/#{file} is missing"
    end
  end

  test "app pages link the manifest and set the theme colour" do
    get new_user_session_path
    assert_select "link[rel=manifest][href='/manifest.webmanifest']"
    assert_select "meta[name=theme-color]", 2
    assert_select "meta[name=viewport][content*='viewport-fit=cover']"
    assert_select "link[rel=apple-touch-icon][href='/apple-touch-icon.png']"
  end
end
