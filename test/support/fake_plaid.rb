# A stand-in for Plaid's API (Plaid::Client.transport): answers each path
# with a canned body and records what was asked. An answer can be a Hash, an
# error code ("ITEM_LOGIN_REQUIRED"), a callable given the request's body,
# or an Array of those, one per call (the last one repeats).
class FakePlaid
  attr_reader :requests
  attr_accessor :routes

  # One bank with a checking account and a card, and nothing on them yet.
  BANK = {
    "/link/token/create" => { "link_token" => "link-sandbox-123" },
    "/item/public_token/exchange" => { "access_token" => "access-sandbox-secret", "item_id" => "item-1" },
    "/item/get" => { "item" => { "item_id" => "item-1", "institution_id" => "ins_1", "institution_name" => "First Platypus Bank", "error" => nil } },
    "/item/remove" => {},
    "/accounts/get" => { "accounts" => [
      { "account_id" => "chk", "name" => "Plaid Checking", "mask" => "0000", "type" => "depository", "subtype" => "checking",
        "balances" => { "current" => 110.1, "available" => 100.07, "iso_currency_code" => "USD" } },
      { "account_id" => "card", "name" => "Plaid Card", "mask" => "3333", "type" => "credit", "subtype" => "credit card",
        "balances" => { "current" => 410.29, "available" => nil, "iso_currency_code" => "USD" } }
    ] }
  }.freeze

  def self.configure!
    Setting.set("plaid_client_id", "client-id")
    Setting.set("plaid_secret", "plaid-server-secret")
    Setting.set("plaid_env", "sandbox")
  end

  def self.sync(added: [], modified: [], removed: [], cursor: "cursor-1", has_more: false, status: "HISTORICAL_UPDATE_COMPLETE")
    { "added" => added, "modified" => modified, "removed" => removed.map { { "transaction_id" => _1, "account_id" => "chk" } },
      "next_cursor" => cursor, "has_more" => has_more, "transactions_update_status" => status }
  end

  # Plaid's own sign: positive is money out.
  def self.row(id, amount, name: "Shop", account: "chk", date: Date.current, pending: false, was: nil, category: "GENERAL_MERCHANDISE_OTHER", **more)
    { "transaction_id" => id, "account_id" => account, "amount" => amount, "iso_currency_code" => "USD", "date" => date.iso8601,
      "name" => name.upcase, "merchant_name" => name, "original_description" => "#{name.upcase} 123", "pending" => pending,
      "pending_transaction_id" => was, "personal_finance_category" => { "detailed" => category } }.merge(more.stringify_keys)
  end

  def initialize(routes = {})
    @routes = BANK.merge("/transactions/sync" => self.class.sync).merge(routes)
    @requests = []
    @calls = Hash.new(0)
  end

  def call(request, uri)
    body = JSON.parse(request.body)
    @requests << [ uri.path, body, request, uri ]
    answer = @routes.fetch(uri.path)
    answer = answer[[ @calls[uri.path], answer.size - 1 ].min] if answer.is_a?(Array)
    @calls[uri.path] += 1
    answer = answer.call(body) if answer.respond_to?(:call)
    return [ 400, {}, { error_code: answer, error_message: "details of #{answer}", request_id: "req" }.to_json ] if answer.is_a?(String)

    [ 200, {}, answer.to_json ]
  end

  def asked(path) = @requests.select { _1.first == path }.map(&:second)

  def install
    Plaid::Client.transport = self
    yield self
  ensure
    Plaid::Client.transport = nil
  end
end
