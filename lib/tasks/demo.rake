# A made-up family budget for trying the app locally (development only):
#   bin/rails demo:load    sign in as demo@example.com / demo-password-123
# The Mercury connection's token is fake, so refreshing says it was turned down.
namespace :demo do
  desc "Load a demo budget with made-up transactions (development only)"
  task load: :environment do
    abort "Development only." unless Rails.env.development?

    # Only made the first time: running it again leaves the people as they
    # are (the colour, name, photo and password someone picked since).
    user = User.find_or_create_by!(email: "demo@example.com") do |person|
      person.assign_attributes(first_name: "Dylan", password: "demo-password-123", admin: true, color: "#4f6ef7")
    end
    partner = User.find_or_create_by!(email: "partner@example.com") do |person|
      person.assign_attributes(first_name: "Sam", last_name: "Rivera", password: "demo-password-123", color: "#e11d48")
    end

    Budget.where(name: "Our budget").destroy_all
    budget = Budget.create!(name: "Our budget", time_zone: "Central Time (US & Canada)", synced_at: 25.minutes.ago)
    [ user, partner ].each { |person| budget.budget_memberships.create!(user: person) }

    connection = budget.mercury_connections.create!(name: "Personal", api_token: "demo-token", added_by: user,
                                                    organization_kind: "personal", organization_name: "Personal", synced_at: 25.minutes.ago)
    checking = budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "demo-checking", name: "Checking", kind: "checking",
                                            last_four: "4821", current_balance_cents: 482_317, available_balance_cents: 482_317)
    savings = budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "demo-savings", name: "Savings", kind: "savings",
                                           last_four: "9930", current_balance_cents: 1_250_000, available_balance_cents: 1_250_000)
    card = budget.bank_accounts.create!(mercury_connection: connection, mercury_id: "demo-credit", name: "Mercury credit", account_type: "credit",
                                        current_balance_cents: -84_211)

    # The plan has been going since two months ago.
    start = Date.current.beginning_of_month << 2
    pay = budget.income_sources.create!(plan_month: start, name: "Dylan's paycheck", amount: "2,850", frequency: "biweekly")
    budget.income_sources.create!(plan_month: start, name: "Sam's paycheck", amount: "1,900", frequency: "semimonthly")

    side = budget.income_sources.create!(plan_month: start, name: "Side business", amount: "", frequency: "monthly")

    cats = {}
    [ [ "Rent", true, "1650" ], [ "Electric", true, "140" ], [ "Gas", true, "60" ], [ "Internet", true, "75" ], [ "Car insurance", true, "118" ] ].each do |name, must, amount|
      cats[name] = budget.categories.create!(plan_month: start, name: name, essential: must, plan_type: "amount", amount: amount)
    end
    # Car insurance every six months, saved for since two months ago.
    cats["Car insurance"].update!(plan_type: "bill", amount: "708", every_months: 6, due_on: Date.current.beginning_of_month >> 3)
    [ [ "Tithe", "10" ], [ "Savings", "15" ], [ "Fun money", "5" ] ].each do |name, percent|
      cats[name] = budget.categories.create!(plan_month: start, name: name, plan_type: "percent", percent: percent, carry_over: name == "Fun money")
    end
    [ [ "Groceries", "800" ], [ "Eating out", "250" ], [ "Gas for the car", "200" ], [ "Subscriptions", "45" ], [ "Kids", "150" ] ].each do |name, amount|
      cats[name] = budget.categories.create!(plan_month: start, name: name, plan_type: "amount", amount: amount)
    end
    # Presents, this month alone, and rent going up in a while.
    budget.categories.create!(name: "Gifts", amount: "400", applies: "only")
    cats["Rent"].class.find(cats["Rent"].id).update!(plan_month: Date.current >> 4, amount: "1,725")

    month = Date.current.beginning_of_month
    n = 0
    add = ->(day, payee, cents, account: checking, filed: nil, status: "sent") do
      n += 1
      date = [ month + (day - 1), Date.current ].min
      t = budget.bank_transactions.create!(bank_account: account, mercury_id: "demo-#{n}", amount_cents: cents, status: status,
                                           kind: "debitCardTransaction", counterparty_name: payee, occurred_at: date.noon, occurred_on: date,
                                           posted_at: date.noon)
      case filed
      when "income" then t.file!(as: "income", income_from: pay, by: user)
      when IncomeSource then t.file!(as: "income", income_from: filed, by: user)
      when "transfer" then t.file!(as: "transfer", by: user)
      when String then t.file!(as: "category", category: cats.fetch(filed), by: [ user, partner ].sample)
      end
    end
    add.(1, "Acme Corp payroll", 285_000, filed: "income")
    add.(1, "Oak Street Apartments", -165_000, filed: "Rent")
    add.(2, "Kroger", -14_322, account: card, filed: "Groceries")
    add.(2, "Netflix", -1_549, account: card, filed: "Subscriptions")
    add.(3, "City Power & Light", -13_288, filed: "Electric")
    add.(3, "Chipotle", -2_814, account: card, filed: "Eating out")
    add.(4, "First Church", -28_500, filed: "Tithe")
    add.(4, "Transfer to Savings", -50_000, filed: "transfer")
    add.(4, "Transfer from Checking", 50_000, account: savings, filed: "transfer")
    add.(5, "Shell #4471", -4_812, account: card)
    add.(5, "Kroger #512", -9_877, account: card)
    add.(6, "Spotify", -1_199, account: card)
    add.(6, "Target", -6_340, account: card)
    add.(7, "Taco Bell", -1_422, account: card)
    add.(7, "Riverside Gas Co", -5_810)
    add.(8, "Amazon", -3_399, account: card, status: "pending")
    add.(8, "Venmo from Grandma", 5_000)
    add.(8, "Website client", 60_000, filed: side)
    add.(9, "Sonic Fiber", -7_500)
    add.(9, "Little Gym", -8_900, account: card)

    FilingRule.learn(budget.bank_transactions.find_by!(counterparty_name: "Netflix"), by: user)
    puts "Loaded #{budget.name}: sign in as demo@example.com / demo-password-123 (or partner@example.com)."
  end
end
