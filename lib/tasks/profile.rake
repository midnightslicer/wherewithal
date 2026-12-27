# A profiler for the pages people keep open (development only):
#   bin/rails profile              every page, 10 runs each
#   RUNS=30 bin/rails profile      more runs, steadier numbers
#   PAGES=/,/plan bin/rails profile
#   DUMP=tmp/profile bin/rails profile   also saves each page's HTML there
#   VIEWS=1 bin/rails profile            and says which templates took the time
#   QUERIES=1 bin/rails profile          and lists every query each page runs
#
# It builds a big made-up budget (a year of history, a full tray, two
# dozen categories), signs in as someone on it, and asks for each page
# in-process the way a browser would, then the way a live refresh would.
# For each page: median and worst time, SQL queries (and any query run
# more than twice: a likely N+1), view time, objects allocated, the HTML's
# size raw and gzipped, and how many elements it has. Then the assets every
# page loads. The budget and person are removed afterwards.
#
# It runs the way production does as far as it can: everything loaded up
# front and no view annotations, so the numbers aren't development noise.
namespace :profile do
  task run: :environment do
    abort "Development only." unless Rails.env.development?
    require "zlib"
    Profiler.new.run
  end
end

desc "Profile the app's pages: time, queries, N+1s, page weight (development only)"
task profile: "profile:run"

class Profiler
  PAGES = %w[/ /?month=PREV /plan /activity /activity?page=2 /rules /banks /budget /agents /account /account/notifications].freeze
  AGENT = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Safari/537.36"
  EMAIL = "profiler@example.invalid"

  def initialize
    @runs = Integer(ENV.fetch("RUNS", 10))
    @pages = ENV["PAGES"]&.split(",") || PAGES
  end

  def run
    ActionView::Base.annotate_rendered_view_with_filenames = false
    Rails.application.eager_load!
    Rails.logger.level = :warn
    ActiveRecord::Base.logger = nil
    build
    session = sign_in
    puts "#{@runs} runs per page · budget of #{@budget.bank_transactions.count} transactions, " \
         "#{@budget.unsorted_transactions.count} unsorted, #{@budget.categories.count} categories\n\n"
    rows = @pages.map { |page| measure(session, page.sub("PREV", (Date.current << 1).strftime("%Y-%m"))) }
    report(rows)
    report_assets(session)
  ensure
    teardown
  end

  private

  def build
    teardown
    @user = User.create!(email: EMAIL, first_name: "Profiler", password: "profiler-password-123", admin: true)
    partner = User.create!(email: "partner-#{EMAIL}", first_name: "Partner", password: "profiler-password-123")
    @budget = Budget.create!(name: "Profiler budget", time_zone: "Central Time (US & Canada)", synced_at: 10.minutes.ago)
    [ @user, partner ].each { |person| @budget.budget_memberships.create!(user: person) }
    connection = @budget.mercury_connections.create!(name: "Personal", api_token: "profiler", added_by: @user,
                                                     organization_kind: "personal", organization_name: "Personal", synced_at: 10.minutes.ago)
    accounts = %w[checking savings].map.with_index do |kind, i|
      @budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "p-#{kind}", name: kind.capitalize, kind: kind,
                                    last_four: "10#{i}0", current_balance_cents: 500_000, available_balance_cents: 500_000)
    end
    accounts << @budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "p-credit", name: "Card",
                                              account_type: "credit", current_balance_cents: -90_000)
    3.times { |i| @budget.income_sources.create!(plan_month: 1.year.ago, name: "Paycheck #{i + 1}", amount: "2,400", frequency: "biweekly") }
    categories = Array.new(24) do |i|
      @budget.categories.create!(plan_month: 1.year.ago, name: "Category #{i + 1}", essential: i < 6, plan_type: i % 5 == 4 ? "percent" : "amount",
                                 amount: (100 + i * 25).to_s, percent: "3")
    end

    now = Time.current
    rows = []
    slice_rows = []
    filings = {}
    payees = Array.new(80) { |i| "Payee #{i} store ##{1000 + i}" }
    365.times do |back|
      day = Date.current - back
      5.times do |k|
        n = rows.size
        filed = back > 3 || k > 1 # the last few days' mostly unsorted: a full tray
        category = categories[n % categories.size]
        income = n % 23 == 0
        filings["p-#{n}"] = category if filed && !income
        rows << { budget_id: @budget.id, bank_account_id: accounts[n % 3].id, mercury_id: "p-#{n}",
                  amount_cents: income ? 240_000 : -(500 + (n * 137) % 20_000), status: "sent", kind: "debitCardTransaction",
                  counterparty_name: payees[n % payees.size], occurred_at: day.noon, occurred_on: day, posted_at: day.noon,
                  filed_as: (income ? "income" : "category" if filed),
                  filed_by_id: (@user.id if filed), filed_via: ("person" if filed), filed_at: (now if filed),
                  created_at: now, updated_at: now }
      end
    end
    # And a tray as full as it gets: a few weeks nobody sorted.
    90.times do |n|
      day = Date.current - (n % 20)
      rows << { budget_id: @budget.id, bank_account_id: accounts[n % 3].id, mercury_id: "p-tray-#{n}", amount_cents: -(900 + n * 31),
                status: n % 9 == 0 ? "pending" : "sent", kind: "debitCardTransaction", counterparty_name: payees[n % payees.size],
                occurred_at: day.noon, occurred_on: day, posted_at: day.noon, filed_as: nil, filed_by_id: nil,
                filed_via: nil, filed_at: nil, created_at: now, updated_at: now }
    end
    rows.each_slice(500) { |slice| BankTransaction.insert_all!(slice) }
    transactions = @budget.bank_transactions.where(mercury_id: filings.keys).index_by(&:mercury_id)
    filings.each_with_index do |(mercury_id, category), index|
      transaction = transactions.fetch(mercury_id)
      parts = index % 7 == 0 ? [ [ category, transaction.amount_cents / 2 ], [ categories[(index + 1) % categories.size], transaction.amount_cents - transaction.amount_cents / 2 ] ]
                               : [ [ category, transaction.amount_cents ] ]
      parts.each_with_index do |(part_category, cents), position|
        slice_rows << { bank_transaction_id: transaction.id, category_id: part_category.id, amount_cents: cents,
                        items: [ { name: "Receipt item", amount_cents: cents.abs } ], position: position,
                        created_at: now, updated_at: now }
      end
    end
    TransactionSlice.insert_all!(slice_rows)
    split_ids = slice_rows.group_by { _1[:bank_transaction_id] }.select { _2.size > 1 }.keys
    MixedPayee.insert_all!(split_ids.map do |id|
      transaction = @budget.bank_transactions.find(id)
      { budget_id: @budget.id, match: transaction.match_key, created_by_id: @user.id, created_at: now, updated_at: now }
    end.uniq { _1[:match] })
    20.times { |i| FilingRule.learn(@budget.bank_transactions.where.not(filed_as: nil).offset(i).first, by: @user) }
  end

  def teardown
    Budget.where(name: "Profiler budget").find_each(&:destroy)
    User.where(email: [ EMAIL, "partner-#{EMAIL}" ]).find_each(&:destroy)
  end

  def sign_in
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.host! "localhost"
    session.get "/users/sign_in", headers: headers
    previous = ActionController::Base.allow_forgery_protection
    begin
      ActionController::Base.allow_forgery_protection = false # in-process profiler, not a public request
      session.post "/users/sign_in", params: { user: { email: EMAIL, password: "profiler-password-123" } },
                                     headers: headers
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end
    session.get "/", headers: headers
    raise "Couldn't sign in (#{session.response.status} #{session.response.location})" unless session.response.ok?

    session
  end

  def headers(extra = {})
    { "User-Agent" => AGENT, "Accept" => "text/html" }.merge(extra)
  end

  Sample = Struct.new(:ms, :queries, :sql_ms, :view_ms, :allocations, :repeats, :all, keyword_init: true)

  # Each template's time over the page's runs (a partial's includes what it
  # renders; a collection is one entry for all its items).
  def view_times
    times = Hash.new(0.0)
    names = %w[render_template render_partial render_collection].map { "#{_1}.action_view" }
    subscribers = names.map do |name|
      ActiveSupport::Notifications.subscribe(name) do |event|
        times[event.payload[:identifier].to_s.delete_prefix("#{Rails.root}/app/views/")] += event.duration
      end
    end
    yield
    times
  ensure
    subscribers&.each { ActiveSupport::Notifications.unsubscribe(_1) }
  end

  def measure(session, path)
    # A live refresh asks with these (Turbo's fetch for a morph).
    refresh = headers("Turbo-Visit" => "true", "X-Turbo-Request-Id" => SecureRandom.uuid)
    session.get path, headers: headers # warm up
    samples = nil
    views = view_times { samples = Array.new(@runs) { |i| sample(session, path, i.odd? ? refresh : headers) } }
    status = session.response.status
    body = session.response.body
    if (dir = ENV["DUMP"])
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "#{path.parameterize.presence || 'month'}.html"), body)
    end
    { path: path, status: status, samples: samples, bytes: body.bytesize, gzip: Zlib.gzip(body).bytesize,
      elements: body.scan(/<[a-z][a-z0-9-]*[\s>]/).size, svgs: body.scan(/<svg[^>]*>\s*<(?!use)/).size,
      views: views.transform_values { _1 / @runs } }
  end

  def sample(session, path, request_headers)
    queries = Hash.new(0)
    sql_ms = 0.0
    view_ms = 0.0
    sql = ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
      next if %w[SCHEMA TRANSACTION].include?(event.payload[:name]) || event.payload[:cached]

      queries[event.payload[:sql].gsub(/\b\d+\b/, "?").gsub(/'[^']*'/, "?")] += 1
      sql_ms += event.duration
    end
    view = ActiveSupport::Notifications.subscribe("process_action.action_controller") do |event|
      view_ms += event.payload[:view_runtime].to_f
    end
    GC.start
    allocated = GC.stat(:total_allocated_objects)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    session.get path, headers: request_headers
    ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
    Sample.new(ms: ms, queries: queries.values.sum, sql_ms: sql_ms, view_ms: view_ms,
               allocations: GC.stat(:total_allocated_objects) - allocated,
               repeats: queries.select { |_, count| count > 2 }, all: queries)
  ensure
    ActiveSupport::Notifications.unsubscribe(sql) if sql
    ActiveSupport::Notifications.unsubscribe(view) if view
  end

  def report(rows)
    puts format("%-24s %4s %8s %8s %6s %7s %7s %8s %8s %7s %5s", "page", "code", "median", "worst", "SQL",
                "SQL ms", "view ms", "allocs", "HTML", "gzip", "elems")
    rows.each do |row|
      s = row[:samples]
      median = ->(values) { values.sort[values.size / 2] }
      puts format("%-24s %4d %6.1fms %6.1fms %6d %7.1f %7.1f %7dk %7.1fk %6.1fk %5d", row[:path], row[:status],
                  median.(s.map(&:ms)), s.map(&:ms).max, median.(s.map(&:queries)), median.(s.map(&:sql_ms)),
                  median.(s.map(&:view_ms)), median.(s.map(&:allocations)) / 1000, row[:bytes] / 1024.0,
                  row[:gzip] / 1024.0, row[:elements])
    end
    puts
    rows.each do |row|
      repeats = row[:samples].flat_map { |s| s.repeats.to_a }.to_h
      next if repeats.empty?

      puts "#{row[:path]}: queries run more than twice in one request (likely N+1):"
      repeats.sort_by { -_2 }.first(8).each { |query, count| puts format("  %3d× %s", count, query.squish.truncate(150)) }
    end
    if ENV["QUERIES"]
      rows.each do |row|
        puts "#{row[:path]}: every query in one request"
        row[:samples].first.all.each { |query, count| puts format("  %2d× %s", count, query.squish.truncate(160)) }
      end
      puts
    end
    if ENV["VIEWS"]
      rows.each do |row|
        puts "#{row[:path]}: time per request in each template"
        row[:views].sort_by { -_2 }.first(8).each { |name, ms| puts format("  %6.1fms %s", ms, name) }
      end
      puts
    end
    heavy = rows.select { |row| row[:svgs] > 40 }
    heavy.each { |row| puts "#{row[:path]}: #{row[:svgs]} inline <svg> icons in the page" }
    puts
  end

  def report_assets(session)
    page = session.response.body
    session.get "/", headers: headers
    page = session.response.body
    puts "Assets every page loads:"
    page.scan(%r{(?:href|src)="(/assets/[^"]+)"}).flatten.uniq.each do |path|
      session.get path
      body = session.response.body
      puts format("  %-60s %7.1fk  gzip %6.1fk  %s", path.truncate(60), body.bytesize / 1024.0,
                  Zlib.gzip(body).bytesize / 1024.0, session.response.headers["Cache-Control"])
    end
  end
end
