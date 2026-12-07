require "net/http"

module Mercury
  # Mercury's banking API (https://docs.mercury.com/reference), read-only,
  # on Net::HTTP. Only the endpoints the docs describe, with their field
  # names; nothing here is guessed:
  #
  #   GET /organization   { organization: { id, kind: personal|business, legalBusinessName, ... } }
  #   GET /accounts       { accounts: [Account], page: { nextPage } }      cursor: start_after
  #   GET /credit         { accounts: [CreditAccount] }                    business only (403 for personal), unpaged
  #   GET /transactions   { transactions: [Transaction], page: { nextPage } } cursor: start_after
  #
  # Personal and business accounts use the same API: an organization's
  # `kind` says which. Tokens go in a Bearer header with their
  # "secret-token:" prefix. A read-only token is all this needs (and needs
  # no IP whitelist).
  #
  # Mercury doesn't publish rate limits for these endpoints, so the app
  # asks rarely (BankRefresh: every two hours, plus one early refresh) and
  # stops at the first 429 rather than retrying.
  class Client
    HOSTS = {
      "production" => "https://api.mercury.com/api/v1",
      "sandbox" => "https://api-sandbox.mercury.com/api/v1"
    }.freeze
    PAGE_SIZE = 500
    MAX_PAGES = 20
    TIMEOUT = 20

    class Error < StandardError; end
    # The token was refused: revoked, expired (Mercury deletes tokens unused
    # for 45 days), mistyped, or for the other environment.
    class Unauthorized < Error; end
    class RateLimited < Error
      attr_reader :retry_after

      def initialize(message, retry_after: nil)
        super(message)
        @retry_after = retry_after
      end
    end

    # Tests swap in a fake that answers #call(Net::HTTPRequest, URI) with
    # [status, headers, body].
    class_attribute :transport, default: nil

    def initialize(token, environment: "production")
      @token = token.to_s.strip
      @token = "secret-token:#{@token}" unless @token.start_with?("secret-token:")
      @base = HOSTS.fetch(environment.to_s) { raise ArgumentError, "unknown Mercury environment #{environment.inspect}" }
    end

    def organization
      get("/organization").fetch("organization", {})
    end

    def accounts
      paged("/accounts", "accounts")
    end

    # Mercury IO credit accounts. The endpoint is for businesses: a personal
    # token gets 403 "This action can only be performed on a business
    # organization", which just means there are none to show. Call it after
    # #accounts, so a refused token has already been noticed there.
    def credit_accounts
      get("/credit").fetch("accounts", [])
    rescue RateLimited
      raise
    rescue Error
      []
    end

    # Every transaction created on or after `since` (a Date), across all
    # accounts, oldest first.
    def transactions(since:)
      paged("/transactions", "transactions", start: since.iso8601, order: "asc")
    end

    private

    def paged(path, key, **query)
      rows = []
      cursor = nil
      MAX_PAGES.times do
        page = get(path, **query, limit: PAGE_SIZE, start_after: cursor)
        rows.concat(Array(page[key]))
        cursor = page.dig("page", "nextPage").presence
        return rows unless cursor
      end
      rows
    end

    def get(path, **query)
      uri = URI("#{@base}#{path}")
      query = query.compact
      uri.query = URI.encode_www_form(query) if query.any?
      request = Net::HTTP::Get.new(uri)
      request["Authorization"] = "Bearer #{@token}"
      request["Accept"] = "application/json"

      status, headers, body = perform(request, uri)
      case status
      when 200..299 then JSON.parse(body.presence || "{}")
      when 401, 403 then raise Unauthorized, "Mercury didn't accept the token (#{status})."
      when 429 then raise RateLimited.new("Mercury asked us to slow down.", retry_after: headers["retry-after"]&.to_i)
      else raise Error, "Mercury answered #{status}#{error_detail(body)}."
      end
    rescue JSON::ParserError
      raise Error, "Mercury sent something that wasn't JSON."
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError => error
      raise Error, "Couldn't reach Mercury (#{error.class.name.demodulize})."
    end

    def perform(request, uri)
      return transport.call(request, uri) if transport

      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
        response = http.request(request)
        [ response.code.to_i, response.each_header.to_h, response.body.to_s ]
      end
    end

    def error_detail(body)
      message = JSON.parse(body.to_s)["errors"]&.then { |errors| errors.is_a?(Hash) ? errors["message"] : nil } rescue nil
      message.present? ? ": #{message.to_s.truncate(120)}" : ""
    end
  end
end
