require "test_helper"

# Whose address the rate limits count, with the TRUSTED_PROXIES the deploy
# sets (config/deploy.yml) and what config/environments/production.rb makes of it.
class TrustedProxiesTest < ActiveSupport::TestCase
  CLOUDFLARE = "172.68.10.20".freeze
  KAMAL_PROXY = "172.18.0.2".freeze # in front of the app, on Docker's network

  # `forwarded`: the X-Forwarded-For header, whose last address kamal-proxy
  # added: whoever connected to it.
  def remote_ip(forwarded)
    ranges = YAML.load(ERB.new(deploy_yml).result).dig("env", "clear", "TRUSTED_PROXIES")
    proxies = ActionDispatch::RemoteIp::TRUSTED_PROXIES + ranges.split(",").map { |range| IPAddr.new(range) }
    request = nil
    app = ->(env) { request = ActionDispatch::Request.new(env); [ 200, {}, [] ] }
    ActionDispatch::RemoteIp.new(app, true, proxies).call("REMOTE_ADDR" => KAMAL_PROXY, "HTTP_X_FORWARDED_FOR" => forwarded)
    request.remote_ip
  end

  # Without the environment only a deploy has.
  def deploy_yml = Rails.root.join("config/deploy.yml").read.gsub(/ENV\.fetch\("\w+"\)/, '"x"')

  test "through Cloudflare it's the visitor, over IPv4 or IPv6" do
    assert_equal "203.0.113.7", remote_ip("203.0.113.7, #{CLOUDFLARE}")
    assert_equal "2001:db8::7", remote_ip("2001:db8::7, 2606:4700::1111")
  end

  test "what a visitor claims to be doesn't count, through Cloudflare or straight to the server" do
    assert_equal "203.0.113.7", remote_ip("198.51.100.1, 203.0.113.7, #{CLOUDFLARE}")
    assert_equal "203.0.113.7", remote_ip("198.51.100.1, 203.0.113.7")
    assert_equal "203.0.113.7", remote_ip("198.51.100.1, #{CLOUDFLARE}, 203.0.113.7")
  end

  test "kamal-proxy passes on what Cloudflare says" do
    assert YAML.load(ERB.new(deploy_yml).result).dig("proxy", "forward_headers")
  end
end
