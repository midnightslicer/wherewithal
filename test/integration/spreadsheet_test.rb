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

  def split_kroger
    bank_transactions(:kroger).split!(slices: [
      { category: categories(:groceries), amount_cents: -8000, note: "=food", items: [ { "name" => "Milk", "amount_cents" => 300 }, { "name" => "Bread" } ] },
      { category: categories(:rent), amount_cents: -4345, note: "Household", items: [ { "name" => "Cleaner", "amount_cents" => 4345 } ] }
    ], by: users(:member))
  end

  def slice_row(id:, total:, category:, amount:, note: "", items: [], payee: "Kroger #512")
    [ @month_start.iso8601, payee, amount, "Category", category, "Checking ••4821", "", "", "sent", id,
      "acct-smiths-checking", note, total, items.to_json ]
  end

  # As downloads were before Bank total: the total in Amount on every row.
  def old_csv(rows)
    headers = TransactionsCsv::HEADERS.map { _1 == "Bank total" ? "Slice amount" : _1 }
    csv(rows.map { |row| row.dup.tap { |old| old[2], old[12] = old[12], old[2] } }, headers: headers)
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

    assert_equal [ "category", "Groceries", users(:member) ], [ bank_transactions(:kroger).reload.filed_as, bank_transactions(:kroger).single_category.name, bank_transactions(:kroger).filed_by ]
    rent_paid = bank_transactions(:rent_paid).reload
    assert_equal [ "Housing", -165000 ], [ rent_paid.single_category.name, rent_paid.amount_cents ]
    assert_equal 0, @budget.categories.find_by!(name: "Housing").amount_cents
    cash = @budget.bank_transactions.find_by!(counterparty_name: "-Farmers market")
    assert_equal [ -1250, @month_start, "eggs", "Groceries" ], [ cash.amount_cents, cash.occurred_on, cash.note, cash.single_category.name ]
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
    assert_equal [ "Lunch out", -925, nil ], [ cash.counterparty_name, cash.amount_cents, cash.filed_as ]
  end

  test "a file without the filing columns leaves filing alone" do
    upload(csv([ [ @month_start.iso8601, "Oak Street Apartments", "-1650", "txn-rent" ] ], headers: [ "Date", "Payee", "Amount", "Transaction ID" ]))
    assert_select "p", text: /nothing in it to change/
    assert_equal "Rent", bank_transactions(:rent_paid).reload.single_category.name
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

  test "cleaning an old import tolerates another request removing it first" do
    FileUtils.mkdir_p(SpreadsheetsController::DIR)
    old = SpreadsheetsController::DIR.join("old-import.csv")
    File.binwrite(old, "old")
    File.utime(2.hours.ago.to_time, 2.hours.ago.to_time, old)
    original_mtime = File.method(:mtime)
    singleton = class << File; self; end
    singleton.alias_method(:mtime_without_race, :mtime)
    singleton.define_method(:mtime) do |path|
      File.delete(path) if path.to_s == old.to_s
      original_mtime.call(path)
    end
    name = SpreadsheetsController.new.send(:keep, "new")
    assert File.exist?(SpreadsheetsController::DIR.join("#{name}.csv"))
    assert_not File.exist?(old)
  ensure
    singleton&.alias_method(:mtime, :mtime_without_race)
    singleton&.remove_method(:mtime_without_race)
    File.delete(SpreadsheetsController::DIR.join("#{name}.csv")) if name && File.exist?(SpreadsheetsController::DIR.join("#{name}.csv"))
  end

  test "a split downloads one row per slice, whose amounts add up, with the bank total and slice details alongside" do
    transaction = split_kroger
    all_rows = download
    rows = CSV.parse(CSV.generate { |out| out << all_rows.headers; all_rows.select { _1["Transaction ID"] == "txn-kroger" }.each { out << _1 } }, headers: true)

    assert_equal 2, rows.size
    assert_equal [ "-80.00", "-43.45" ], rows.map { _1["Amount"] }
    assert_equal @budget.bank_transactions.sum(:amount_cents), all_rows.sum { (BigDecimal(_1["Amount"]) * 100).to_i }
    assert_equal [ "Category", "Category" ], rows.map { _1["Filed as"] }
    assert_equal [ "Groceries", "Rent" ], rows.map { _1["Category"] }
    assert_equal [ "-123.45", "-123.45" ], rows.map { _1["Bank total"] }
    assert_equal [ "'=food", "Household" ], rows.map { _1["Slice note"] }
    assert_equal [ transaction.slices.first.items, transaction.slices[1].items ], rows.map { _1["Receipt items"] }.map { JSON.parse(_1) }
    assert_nil rows.first["Note"]
  end

  test "a downloaded split round trips without changing slice ids, notes or receipt items" do
    transaction = split_kroger
    before = transaction.slices.map { [ _1.id, _1.note, _1.items ] }
    upload(download.to_csv)

    assert_select "p", text: /nothing in it to change/
    assert_select "button", text: /Import/, count: 0
    assert_equal before, transaction.reload.slices.map { [ _1.id, _1.note, _1.items ] }
  end

  test "an archived category keeps its slices through a spreadsheet round trip" do
    transaction = split_kroger
    groceries = categories(:groceries)
    groceries.retire!
    before = transaction.slices.map { [ _1.id, _1.category_id, _1.note, _1.items ] }
    upload(download.to_csv)

    assert_select "p", text: /nothing in it to change/
    assert_equal before, transaction.reload.slices.map { [ _1.id, _1.category_id, _1.note, _1.items ] }
    assert_not @budget.categories.exists?(name: "Groceries")
    assert_equal groceries, transaction.slices.first.category
  end

  test "slice categories, amounts, notes and items can be changed together, making an unknown category" do
    transaction = split_kroger
    all_rows = download
    rows = CSV.parse(CSV.generate { |out| out << all_rows.headers; all_rows.select { _1["Transaction ID"] == "txn-kroger" }.each { out << _1 } }, headers: true)
    rows.first["Category"] = "Household"
    rows.first["Amount"] = "-90.00"
    rows.first["Slice note"] = "Cleaning"
    rows.first["Receipt items"] = [ { "name" => "Soap", "amount_cents" => 9000 } ].to_json
    rows[1]["Amount"] = "-33.45"
    upload(CSV.generate { |out| out << rows.headers; rows.each { out << _1 } })
    assert_select "li", text: /Change 1 transaction/
    assert_select "li", text: /Household/
    post import_spreadsheet_path

    assert_equal [ [ "Household", -9000, "Cleaning", [ { "name" => "Soap", "amount_cents" => 9000 } ] ],
                   [ "Rent", -3345, "Household", [ { "name" => "Cleaner", "amount_cents" => 4345 } ] ] ],
                 transaction.reload.slices.map { [ _1.category.name, _1.amount_cents, _1.note, _1.items ] }
    assert_equal 0, @budget.categories.find_by!(name: "Household").amount_cents
    assert_equal users(:member), transaction.filed_by
  end

  test "slice rows can split an unfiled bank transaction" do
    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100", note: "Food"),
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-23.45")
    ]))
    assert_select "li", text: /Change 1 transaction/
    post import_spreadsheet_path

    transaction = bank_transactions(:kroger).reload
    assert transaction.split?
    assert_equal [ -10000, -2345 ], transaction.slices.map(&:amount_cents)
    assert_equal "Food", transaction.slices.first.note
  end

  test "an unknown bank transaction with repeated ids is added once with its slices" do
    upload(csv([
      slice_row(id: "txn-new-split", total: "-20", category: "Groceries", amount: "-12.50", payee: "New Shop"),
      slice_row(id: "txn-new-split", total: "-20", category: "Rent", amount: "-7.50", payee: "New Shop")
    ]))
    assert_select "li", text: /Add 1 bank transaction/
    assert_difference -> { @budget.bank_transactions.count } => 1 do
      post import_spreadsheet_path
    end

    transaction = @budget.bank_transactions.find_by!(mercury_id: "txn-new-split")
    assert transaction.split?
    assert_equal [ -1250, -750 ], transaction.slices.map(&:amount_cents)
    assert_equal bank_accounts(:smiths_checking), transaction.bank_account
  end

  test "non-adjacent rows sharing an id are still one split" do
    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
      slice_row(id: "txn-rent", total: "-1650", category: "Rent", amount: "-1650", payee: "Oak Street Apartments"),
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-23.45")
    ]))
    assert_select "li", text: /Change 1 transaction/
    post import_spreadsheet_path

    assert_equal [ -10000, -2345 ], bank_transactions(:kroger).reload.slices.map(&:amount_cents)
    assert_equal 1, bank_transactions(:rent_paid).reload.slices.count
  end

  test "a mix of category and unfiled rows for one id is rejected with its first row number" do
    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
      [ @month_start.iso8601, "Kroger #512", "-123.45", "To sort", "", "Checking ••4821", "", "", "sent", "txn-kroger",
        "acct-smiths-checking", "", "-23.45", "[]" ]
    ]))
    assert_select "li", text: /Row 2 and the other rows with Transaction ID txn-kroger mix categories with Income, Transfer or To sort/
    assert_select "p", text: /nothing in it to change/
    post import_spreadsheet_path
    assert_nil bank_transactions(:kroger).reload.filed_as
  end

  test "slice amounts must add up to the bank total and keep its sign" do
    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-20")
    ]))
    assert_select "li", text: /Row 2 and its other slices add up/
    assert_select "p", text: /nothing in it to change/

    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-223.45"),
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "100")
    ]))
    assert_select "li", text: /Row 3 has a slice amount with a different sign/
  end

  test "receipt items must be a JSON list of named items, with row numbers for bad ones" do
    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100", items: []).tap { _1[-1] = "not json" },
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-23.45")
    ]))
    assert_select "li", text: /Row 2 has Receipt items that aren't valid JSON/
    assert_select "p", text: /nothing in it to change/

    upload(csv([ slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-123.45", items: [ { "cost" => 1 } ]) ]))
    assert_select "li", text: /Row 2 has an invalid receipt item 1/
  end

  test "one row cannot stand in for an existing split, and repeated rows must describe the same transaction" do
    transaction = split_kroger
    upload(csv([ slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-123.45") ]))
    assert_select "li", text: /Row 2 is only one row for a transaction split into 2 slices/
    assert_equal 2, transaction.reload.slices.count

    upload(csv([
      slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
      slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-23.45", payee: "Different shop")
    ]))
    assert_select "li", text: /Row 2 and the other rows with Transaction ID txn-kroger have different dates, payees, amounts or accounts/
    assert_equal 2, transaction.reload.slices.count
  end

  test "a downloaded category row can move to Income, Transfer or the tray, bank total and all" do
    rows = download
    rent = rows.find { _1["Transaction ID"] == "txn-rent" }
    assert_equal "-1650.00", rent["Bank total"]
    rent["Filed as"] = "Income"
    rent["Category"] = ""
    upload(CSV.generate { |out| out << rows.headers; out << rent.fields })
    assert_select "li", text: /Row \d/, count: 0
    post import_spreadsheet_path
    rent_paid = bank_transactions(:rent_paid).reload
    assert_equal [ "income", [] ], [ rent_paid.filed_as, rent_paid.slices.to_a ]

    rows = download
    rent = rows.find { _1["Transaction ID"] == "txn-rent" }
    rent["Filed as"] = "Category"
    rent["Category"] = "Rent"
    upload(CSV.generate { |out| out << rows.headers; out << rent.fields })
    post import_spreadsheet_path
    rows = download
    rent = rows.find { _1["Transaction ID"] == "txn-rent" }
    rent["Filed as"] = "To sort"
    rent["Category"] = ""
    upload(CSV.generate { |out| out << rows.headers; out << rent.fields })
    post import_spreadsheet_path
    assert_nil bank_transactions(:rent_paid).reload.filed_as
  end

  test "one row can move a split to Transfer" do
    transaction = split_kroger
    row = slice_row(id: "txn-kroger", total: "-123.45", category: "", amount: "-80.00")
    row[3] = "Transfer"
    upload(csv([ row ]))
    assert_select "li", text: /Row \d/, count: 0
    post import_spreadsheet_path
    assert_equal [ "transfer", 0 ], [ transaction.reload.filed_as, transaction.slices.count ]
  end

  test "a current category wins over a removed one with the same name" do
    old = @budget.all_categories.create!(name: "Groceries", plan_type: "amount", amount_cents: 0, archived_at: 1.day.ago)
    rows = download
    kroger = rows.find { _1["Transaction ID"] == "txn-kroger" }
    kroger["Filed as"] = "Category"
    kroger["Category"] = "Groceries"
    upload(CSV.generate { |out| out << rows.headers; out << kroger.fields })
    post import_spreadsheet_path
    assert_equal categories(:groceries), bank_transactions(:kroger).reload.single_category
    assert_not_equal old, categories(:groceries)
  end

  test "cash rows keep working and cannot be split" do
    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "8", payee: "Lunch", occurred_on: @yesterday.to_s,
                                                         to: "category-#{categories(:groceries).id}" } }
    cash = @budget.bank_transactions.find_by!(counterparty_name: "Lunch")
    upload(csv([
      slice_row(id: cash.mercury_id, total: "-8", category: "Groceries", amount: "-5", payee: "Lunch"),
      slice_row(id: cash.mercury_id, total: "-8", category: "Rent", amount: "-3", payee: "Lunch")
    ]))
    assert_select "li", text: /Row 2 splits a cash transaction/
    assert_equal 1, cash.reload.slices.count
    assert_equal "Groceries", cash.single_category.name
  end

  test "a draft split downloads as one unfiled row and round trips without losing its slices" do
    transaction = split_kroger
    transaction.unfile!
    before = transaction.slices.map { [ _1.id, _1.note, _1.items ] }
    upload(download.to_csv)

    assert_select "p", text: /nothing in it to change/
    assert_equal before, transaction.reload.slices.map { [ _1.id, _1.note, _1.items ] }
    assert_nil transaction.filed_as
  end

  test "split rows without a bank total are explained rather than guessed" do
    row = slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100")
    row.delete_at(12) # Bank total
    upload(csv([ row, row ], headers: TransactionsCsv::HEADERS - [ "Bank total" ]))
    assert_select "li", text: /Row 2 has split rows but no Bank total column/
    assert_select "p", text: /nothing in it to change/
  end

  test "another budget's people can't download this one" do
    sign_in users(:outsider)
    rows = download
    assert_equal [ "txn-joneses" ], rows.map { _1["Transaction ID"] }
  end

  test "an older download, with the total in Amount and parts in Slice amount, still imports" do
    transaction = split_kroger
    items = transaction.slices.map(&:items)
    same = [ slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-80.00", note: "=food", items: items[0]),
             slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-43.45", note: "Household", items: items[1]) ]
    upload(old_csv(same))
    assert_select "p", text: /nothing in it to change/

    upload(old_csv([ slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
                     slice_row(id: "txn-kroger", total: "-123.45", category: "Rent", amount: "-23.45") ]))
    post import_spreadsheet_path
    assert_equal [ -10000, -2345 ], transaction.reload.slices.map(&:amount_cents)
  end

  test "a row added by hand to split a charge needn't repeat the bank total" do
    upload(csv([ slice_row(id: "txn-kroger", total: "-123.45", category: "Groceries", amount: "-100"),
                 slice_row(id: "txn-kroger", total: "", category: "Rent", amount: "-23.45") ]))
    post import_spreadsheet_path
    assert_equal [ -10000, -2345 ], bank_transactions(:kroger).reload.slices.map(&:amount_cents)

    upload(csv([ slice_row(id: "txn-new", total: "", category: "Groceries", amount: "-10"),
                 slice_row(id: "txn-new", total: "", category: "Rent", amount: "-5") ]))
    assert_select "li", text: /Row 2 has split rows but no Bank total/
  end

  test "cash downloads without a bank total and its Amount can be changed" do
    post cash_transactions_path, params: { cash_entry: { direction: "out", amount: "8", payee: "Lunch", occurred_on: @yesterday.to_s,
                                                         to: "category-#{categories(:groceries).id}" } }
    rows = download(from: @yesterday)
    lunch = rows.find { _1["Payee"] == "Lunch" }
    assert_equal [ "-8.00", nil ], lunch.fields("Amount", "Bank total")
    lunch["Amount"] = "-9.50"
    upload(csv([ lunch.fields ]))
    post import_spreadsheet_path
    cash = @budget.bank_transactions.find_by!(counterparty_name: "Lunch")
    assert_equal [ -950, categories(:groceries) ], [ cash.amount_cents, cash.single_category ]
  end

  test "changing a refund's parts by spreadsheet keeps its link to the purchase" do
    charge = split_kroger
    refund = @budget.bank_transactions.create!(bank_account: bank_accounts(:smiths_checking), mercury_id: "txn-refund", amount_cents: 2500,
      status: "sent", counterparty_name: "Kroger #512", occurred_at: Time.current, occurred_on: @month_start)
    refund.split!(slices: [ { category: categories(:groceries), amount_cents: 2500 } ], refund_of: charge)
    row = download.find { _1["Transaction ID"] == "txn-refund" }
    row["Slice note"] = "Milk back"
    upload(csv([ row.fields ]))
    post import_spreadsheet_path
    assert_equal [ charge, "Milk back" ], refund.reload.then { [ _1.refund_of, _1.slices.sole.note ] }
  end

  test "a $0 transaction round trips" do
    bank_transactions(:kroger).update!(amount_cents: 0)
    bank_transactions(:kroger).file!(as: "category", category: categories(:groceries))
    upload(download.to_csv)
    assert_select "li", text: /Row \d/, count: 0
    assert_select "p", text: /nothing in it to change/
  end

  test "a row moving to a removed category's name makes a current one; one already there stays" do
    old = @budget.categories.create!(name: "Gifts", amount: "20")
    rent = bank_transactions(:rent_paid)
    rent.file!(as: "category", category: old)
    old.retire!
    rows = download
    kroger, rent_row = %w[txn-kroger txn-rent].map { |id| rows.find { _1["Transaction ID"] == id } }
    kroger["Filed as"] = "Category"
    kroger["Category"] = "Gifts"
    rent_row["Slice note"] = "December"
    upload(csv([ kroger.fields, rent_row.fields ]))
    post import_spreadsheet_path

    current = @budget.categories.find_by!(name: "Gifts")
    assert_not_equal old, current
    assert_equal current, bank_transactions(:kroger).reload.single_category
    assert_equal [ old, "December" ], rent.reload.slices.sole.then { [ _1.category, _1.note ] }
  end
end
