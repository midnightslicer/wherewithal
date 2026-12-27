require "net/http"

module Plaid
  # Plaid's API (https://plaid.com/docs/api), on Net::HTTP. Only documented
  # endpoints, all POST with JSON:
  #
  #   /link/token/create           a token the browser opens Plaid Link with
  #   /item/public_token/exchange  what Link gives back => an access token
  #   /item/get                    which bank it is, and whether it needs signing in again
  #   /item/remove                 forget it (and stop being charged for it)
  #   /accounts/get                accounts with the balances Plaid last saw (free; not the paid live balance)
  #   /transactions/sync           what was added, modified and removed since a cursor
  #
  # The server's own keys (AppSettings, PLAID_*) go in headers, and errors
  # never repeat what was sent, so neither they nor a token reach a log.
  class Client
    HOSTS = { "production" => "https://production.plaid.com", "sandbox" => "https://sandbox.plaid.com" }.freeze
    VERSION = "2020-09-14"
    TIMEOUT = 30
    PAGE_SIZE = 500
    MAX_PAGES = 100
    # Plaid's data changed between two pages: start again from the first.
    RESTART = "TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION"
    MAX_STARTS = 4

    # `code` is Plaid's error_code ("ITEM_LOGIN_REQUIRED"), nil when Plaid
    # couldn't be reached.
    class Error < StandardError
      attr_reader :code

      def initialize(message, code: nil)
        super(message)
        @code = code
      end
    end

    # Everything since a cursor: `pages` in order, the `cursor` to save with
    # them, and whether Plaid has finished fetching the account's history.
    Changes = Data.define(:pages, :cursor, :complete)

    # Tests swap in a fake that answers #call(Net::HTTPRequest, URI) with
    # [status, headers, body], as for Mercury::Client.
    class_attribute :transport, default: nil

    def initialize(access_token = nil)
      @access_token = access_token
      @base = HOSTS.fetch(AppSettings.plaid_environment)
    end

    # A token for Plaid Link: for a new bank, or (made with an access token)
    # to sign in again at one that's connected; `choose_accounts` also lets
    # the person change which accounts are shared.
    def link_token(user:, redirect_uri: nil, choose_accounts: false)
      body = { client_name: AppSettings.app_name.first(30), language: "en", country_codes: [ "US" ],
               user: { client_user_id: user.id.to_s }, redirect_uri: redirect_uri }
      body.merge!(
        if @access_token
          { access_token: @access_token, update: ({ account_selection_enabled: true } if choose_accounts) }
        else
          { products: [ "transactions" ], transactions: { days_requested: days_of_history },
            account_filters: { depository: { account_subtypes: [ "all" ] }, credit: { account_subtypes: [ "all" ] } } }
        end
      )
      post("/link/token/create", body.compact).fetch("link_token")
    end

    # { "access_token", "item_id" }
    def exchange(public_token) = post("/item/public_token/exchange", { public_token: public_token })

    def item = post("/item/get", with_token).fetch("item")
    def accounts = post("/accounts/get", with_token).fetch("accounts")
    def remove_item = post("/item/remove", with_token)

    # Every page since `cursor` (nil: from the start), or an error and none.
    def transaction_changes(cursor)
      starts = 0
      begin
        starts += 1
        read_changes(cursor)
      rescue Error => error
        retry if error.code == RESTART && starts < MAX_STARTS
        raise
      end
    end

    private

    # Back to the start of last month, as MercuryImport's first read.
    def days_of_history = (Date.current - Date.current.prev_month.beginning_of_month).to_i + 1

    def with_token(**body) = { access_token: @access_token, **body }

    def read_changes(cursor)
      pages = []
      at = cursor
      loop do
        raise Error, "There's more than we can read in one go." if pages.size == MAX_PAGES

        page = post("/transactions/sync", with_token(cursor: at, count: PAGE_SIZE, options: { include_original_description: true }).compact)
        pages << page
        at = page["next_cursor"].presence || at # blank until Plaid has fetched anything
        break unless page["has_more"]
      end
      Changes.new(pages: pages, cursor: at, complete: pages.last["transactions_update_status"] == "HISTORICAL_UPDATE_COMPLETE")
    end

    def post(path, body)
      uri = URI("#{@base}#{path}")
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["Plaid-Version"] = VERSION
      request["PLAID-CLIENT-ID"] = AppSettings.value("plaid_client_id").to_s.strip
      request["PLAID-SECRET"] = AppSettings.value("plaid_secret").to_s.strip
      request.body = body.to_json

      status, _headers, answer = perform(request, uri)
      # Dollars as BigDecimal, so no amount passes through a float.
      parsed = JSON.parse(answer.presence || "{}", decimal_class: BigDecimal)
      return parsed if (200..299).cover?(status)

      raise error_from(parsed, status)
    rescue JSON::ParserError
      raise Error, "Plaid sent something we couldn't read."
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError => error
      raise Error, "Couldn't reach Plaid (#{error.class.name.demodulize})."
    end

    def error_from(answer, status)
      code = answer["error_code"]
      Rails.logger.warn("Plaid answered #{status} #{code} (request #{answer['request_id']})")
      if answer["error_message"].to_s.match?(/redirect uri/i)
        return Error.new("This server's address isn't on Plaid's list of allowed redirect URIs. Whoever runs it can add it: " \
                         "the address is in Admin > Settings.", code: code)
      end

      Error.new(answer["display_message"].presence || "Plaid answered #{code || status}.", code: code)
    end

    def perform(request, uri)
      return transport.call(request, uri) if transport

      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: TIMEOUT, read_timeout: TIMEOUT) do |http|
        response = http.request(request)
        [ response.code.to_i, response.each_header.to_h, response.body.to_s ]
      end
    end
  end
end
