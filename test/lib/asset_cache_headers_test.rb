require "test_helper"
require Rails.root.join("lib/middleware/asset_cache_headers")

class AssetCacheHeadersTest < ActiveSupport::TestCase
  def cache_control(path, status: 200)
    app = ->(_env) { [ status, { "cache-control" => "public, max-age=3600" }, [] ] }
    AssetCacheHeaders.new(app).call("PATH_INFO" => path).second["cache-control"]
  end

  test "an asset with a digest in its name is kept for good" do
    %w[/assets/application-4b3bd749.css /assets/chunk-KFBVAPLI.digested.js /assets/application-4b3bd749.js.map].each do |path|
      [ 200, 206, 304 ].each { |status| assert_equal "public, max-age=31536000, immutable", cache_control(path, status: status), path }
    end
  end

  test "an answer without the file is never kept" do
    [ 404, 500, 302 ].each { |status| assert_equal "no-store", cache_control("/assets/application-4b3bd749.css", status: status) }
  end

  test "everything else is left as it was" do
    %w[/assets/application.css /assets/color-something.js /icon.png /offline.html /].each do |path|
      assert_equal "public, max-age=3600", cache_control(path), path
    end
    assert_equal "public, max-age=3600", cache_control("/", status: 404)
  end
end
