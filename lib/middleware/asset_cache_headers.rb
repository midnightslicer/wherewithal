# How long browsers, and a CDN in front of the server, may keep the files
# under /assets/. Goes before ActionDispatch::Static in production
# (config/environments/production.rb), which gives every file in public/ the
# same short life: right for the icons and offline.html, whose names stay
# the same when they change, but an asset's name carries a digest of what's
# in it (Propshaft's, or esbuild's "-ABCD1234.digested.js"), so it can be
# kept for good.
#
# An answer without the file is never kept: a 404 seen in the middle of a
# deploy would otherwise stay at the CDN after the file arrives.
class AssetCacheHeaders
  PREFIX = "/assets/".freeze
  # hearth-b4000e15.css, or chunk-ABCD1234.digested.js.
  DIGESTED = /-(\h{8,128}|[0-9a-zA-Z]{7,128}\.digested)\.[a-zA-Z0-9.]+\z/
  FOR_GOOD = "public, max-age=31536000, immutable".freeze
  FOUND = [ 200, 206, 304 ].freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    path = env["PATH_INFO"].to_s
    if path.start_with?(PREFIX)
      if FOUND.exclude?(status)
        headers["cache-control"] = "no-store"
      elsif path.match?(DIGESTED)
        headers["cache-control"] = FOR_GOOD
      end
    end
    [ status, headers, body ]
  end
end
