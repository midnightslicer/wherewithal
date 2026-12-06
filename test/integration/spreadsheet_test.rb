require "test_helper"
require "csv"

class SpreadsheetTest < ActionDispatch::IntegrationTest
  setup do
    sign_in users(:member)
    @budget = budgets(:smiths)
    @month_start = Date.current.beginning_of_month
    # Two days back: never "in the future" on the budget's own clock.
    @yesterday = Date.current - 2
  end

  def download(from: @month_start, to: Date.current, **params)
    get download_spreadsheet_path(from: from, to: to, **params)
    assert_response :success
    CSV.parse(response.body.delete_prefix("﻿"), headers: true)
  end

  def upload(text)
    file = Tempfile.new([ "import", ".csv" ])
    file.write(text)
    file.rewind
    post preview_spreadsheet_path, params: { file: Rack::Test::UploadedFile.new(file.path, "text/csv", original_filename: "mine.csv") }
  end

  def csv(rows, headers: TransactionsCsv::HEADERS)
    CSV.generate { |out| out << headers; rows.each { out << _1 } }
  end

  test "Activity links to the spreadsheet page, which has dates to choose" do
    get bank_transactions_path
    assert_select "a[href=?]", spreadsheet_path, text: /Spreadsheet/

    get spreadsheet_path(from: "2025-01-01", to: "2025-12-31")
    assert_select "input[name=from][value=?]", "2025-01-01"
    assert_select "input[name=to][value=?]", "2025-12-31"
    assert_select "a.status-chip[aria-current]", "Last year" if Date.current.year == 2026
  end

  test "downloads only this budget's transactions, only between the dates" do
    rows = download
    assert_equal TransactionsCsv::HEADERS, rows.headers
    assert_equal "no-store", response.headers["Cache-Control"]
    assert_match(/attachment; filename="the-smiths-transactions-#{@month_start.iso8601}-to-#{Date.current.iso8601}\.csv"/, response.headers["Content-Disposition"])

    kroger = rows.find { _1["Transaction ID"] == "txn-kroger" }
    assert_equal [ @month_start.iso8601, "Kroger #512", "-123.45", "To sort", nil, "Checking ••4821", "acct-smiths-checking" ],
                 kroger.fields("Date", "Payee", "Amount", "Filed as", "Category", "Account", "Account ID")
    rent = rows.find { _1["Transaction ID"] == "txn-rent" }
    assert_equal [ "-1650.00", "Category", "Rent" ], rent.fields("Amount", "Filed as", "Category")
    assert_not rows.any? { _1["Payee"] == "Jones Secret Vendor" }

    assert_equal 0, download(from: @month_start.prev_month, to: @month_start - 1).size
  end

  test "cancelled ones are left out, and text a spreadsheet would run as a formula isn't" do
    bank_transactions(:kroger).update!(counterparty_name: "=HYPERLINK(\"http://evil\")")
    bank_transactions(:rent_paid).update!(status: "cancelled")
    rows = download
    assert_equal "'=HYPERLINK(\"http://evil\")", rows.find { _1["Transaction ID"] == "txn-kroger" }["Payee"]
    assert_nil rows.find { _1["Transaction ID"] == "txn-rent" }
  end

  test "bad dates download nothing" do
    get download_spreadsheet_path(from: "soon", to: Date.current)
    assert_redirected_to spreadsheet_path
    get download_spreadsheet_path(from: Date.current, to: Date.current - 5)
    assert_redirected_to spreadsheet_path
    assert_match "after the end date", flash[:alert]
  end

  test "a round trip: check first, then change filings, make a category, add cash" do
    rows = download
    kroger = rows.find { _1["Transaction ID"] == "txn-kroger" }
    kroger["Filed as"] = "Category"
    kroger["Category"] = "groceries" # any case
    rent = rows.find { _1["Transaction ID"] == "txn-rent" }
    rent["Category"] = "Housing"
    rent["Amount"] = "-1.00" # the bank's word stands
    text = CSV.generate do |out|
      out << rows.headers
      rows.each { out << _1 }
      out << [ "12/1/#{Date.current.year}", "'-Farmers market", "($12.50)", "", "Groceries", "", "eggs", "", "", "", "" ]
    end
    text = text.sub("12/1/#{Date.current.year}", @month_start.strftime("%-m/%-d/%Y"))

    upload(text)
    assert_response :success
    assert_select "h1", "Import mine.csv?"
    assert_select "li", text: /Change 2 transactions/
    assert_select "li", text: /Add 1 cash transaction/
    assert_select "li", text: /Housing/
    assert_select "li", text: /1 bank transaction had a different date, payee or amount/
    assert_nil bank_transactions(:kroger).reload.filed_as # nothing yet
    assert_nil @budget.categories.find_by(name: "Housing")

    assert_difference -> { @budget.bank_transactions.count } => 1 do
      post import_spreadsheet_path
    end
    assert_redirected_to bank_transactions_path
    assert_match "changed 2 transactions, added 1 cash transaction, and made 1 category (Housing)", flash[:notice]

    assert_equal [ "category", "Groceries", users(:member) ], [ bank_transactions(:kroger).reload.filed_as, bank_transactions(:kroger).category.name, bank_transactions(:kroger).filed_by ]
    rent_paid = bank_transactions(:rent_paid).reload
    assert_equal [ "Housing", -165000 ], [ rent_paid.category.name, rent_paid.amount_cents ]
    assert_equal 0, @budget.categories.find_by!(name: "Housing").amount_cents
    cash = @budget.bank_transactions.find_by!(counterparty_name: "-Farmers market")
    assert_equal [ -1250, @month_start, "eggs", "Groceries" ], [ cash.amount_cents, cash.occurred_on, cash.note, cash.category.name ]
    assert cash.cash?

    # The same file again changes nothing.
    upload(CSV.generate { |out| out << rows.headers; download.each { out << _1 } })
    assert_select "p", text: /nothing in it to change/
    assert_select "button", text: /Import/, count: 0
  end

  test "cash can be changed in full; an empty filing goes back to the tray" do
    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "8", payee: "Lunch", occurred_on: @yesterday.to_s,
                                                         to: "category-#{categories(:groceries).id}" } }
    rows = download(from: @yesterday)
    lunch = rows.find { _1["Payee"] == "Lunch" }
    lunch["Payee"] = "Lunch out"
    lunch["Amount"] = "-9.25"
    lunch["Filed as"] = "To sort"
    lunch["Category"] = ""
    upload(CSV.generate { |out| out << rows.headers; out << lunch })
    post import_spreadsheet_path

    cash = @budget.bank_transactions.find_by!(mercury_id: lunch["Transaction ID"])
    assert_equal [ "Lunch out", -925, nil, nil ], [ cash.counterparty_name, cash.amount_cents, cash.filed_as, cash.category ]
  end

  test "a file without the filing columns leaves filing alone" do
    upload(csv([ [ @month_start.iso8601, "Oak Street Apartments", "-1650", "txn-rent" ] ], headers: [ "Date", "Payee", "Amount", "Transaction ID" ]))
    assert_select "p", text: /nothing in it to change/
    assert_equal "Rent", bank_transactions(:rent_paid).reload.category.name
  end

  test "bank transactions from another server are added to their account, or explained" do
    upload(csv([
      [ "2025-03-02", "Old Hardware", "-40", "Income", "", "Checking", "", "OLD HW", "sent", "txn-old-1", "acct-smiths-checking" ],
      [ "2025-03-03", "Elsewhere", "-5", "", "", "Savings ••9", "", "", "", "txn-old-2", "acct-not-here" ],
      [ "2025-03-04", "Not mine", "-5", "", "", "", "", "", "", "txn-old-3", "acct-joneses-checking" ],
      [ "never", "Bad date", "-5", "", "", "", "", "", "", "", "" ],
      [ "2025-03-05", "Odd filing", "-5", "Somewhere", "", "", "", "", "", "", "" ]
    ]))
    assert_select "li", text: /Add 1 bank transaction/
    assert_select "li", text: /Row 3 is from a bank account that isn't connected to The Smiths \(Savings ••9\)/
    assert_select "li", text: /Row 4 is from a bank account that isn't connected/
    assert_select "li", text: /Row 5 has a date we can't read/
    assert_select "li", text: /Row 6 is filed as “Somewhere”/
    post import_spreadsheet_path

    old = @budget.bank_transactions.find_by!(mercury_id: "txn-old-1")
    assert_equal [ bank_accounts(:smiths_checking), -4000, "income", "OLD HW", Date.new(2025, 3, 2) ],
                 [ old.bank_account, old.amount_cents, old.filed_as, old.bank_description, old.occurred_on ]
    assert_not BankTransaction.exists?(mercury_id: "txn-old-3")
  end

  test "an import never reaches another budget" do
    secret = bank_transactions(:joneses_secret)
    upload(csv([ [ secret.occurred_on.iso8601, "Mine now", "-1", "Income", "", "", "", "", "", "txn-joneses", "" ] ]))
    assert_select "li", text: /Row 2 is from a bank account that isn't connected/
    assert_nil secret.reload.filed_as
    assert_equal budgets(:joneses).id, secret.budget_id
  end

  test "a checked file is only imported into the budget it was checked for, and only once" do
    upload(csv([ [ @yesterday.iso8601, "Coffee", "-3", "", "", "", "", "", "", "", "" ] ]))
    budgets(:joneses).budget_memberships.create!(user: users(:member))
    post switch_budget_path, params: { budget_id: budgets(:joneses).id }
    post import_spreadsheet_path
    assert_redirected_to spreadsheet_path
    assert_match "for another budget", flash[:alert]
    assert_not BankTransaction.exists?(counterparty_name: "Coffee")

    post switch_budget_path, params: { budget_id: @budget.id }
    upload(csv([ [ @yesterday.iso8601, "Coffee", "-3", "", "", "", "", "", "", "", "" ] ]))
    post import_spreadsheet_path
    post import_spreadsheet_path
    assert_match "timed out", flash[:alert]
    assert_equal 1, @budget.bank_transactions.where(counterparty_name: "Coffee").count
  end

  test "a file that isn't a spreadsheet of transactions is turned away" do
    upload("name,colour\nbob,red\n")
    assert_redirected_to spreadsheet_path
    assert_match "no Date, Payee, and Amount columns", flash[:alert]

    upload("Date,Payee,Amount\n\"unclosed,1,2\n")
    assert_redirected_to spreadsheet_path
    assert_match "isn't a spreadsheet we can read", flash[:alert]
  end

  test "another budget's people can't download this one" do
    sign_in users(:outsider)
    rows = download
    assert_equal [ "txn-joneses" ], rows.map { _1["Transaction ID"] }
  end
end
