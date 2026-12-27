require "csv"

# A budget's transactions as a spreadsheet (CSV), and back.
#
# Out: one row per transaction between two dates (optionally one account),
# for tax software, a printout, or editing in a spreadsheet. A split
# transaction has one row per slice, all sharing its Transaction ID: Amount
# is that slice's part, so the column adds up, and Bank total is the whole
# charge. (Cash has no Bank total.) For income, Category says which: the
# income source's name, or "Other income".
# Cancelled and failed ones are left out: they never moved money.
#
# In (Import): the same columns, or an older download's, where Amount was
# the bank's total on every row and Slice amount the part. Rows sharing a
# Transaction ID are one transaction's slices. Each is changed: where it's filed (any transaction),
# its slices, and for cash also its date, payee, amount and note (bank
# details are the bank's: Mercury's next refresh would put them back);
#   - a Mercury ID that isn't here yet is added to its account, found by
#     Account ID (moving to another server, where Mercury only fills in the
#     last month or so); the account must be connected first;
#   - a "cash-" ID or no ID at all is added as cash.
# Rows missing from the file are left alone: an import never removes
# anything. Categories named in the file that the budget doesn't have are
# made (planned at $0). Nothing is saved until Import#apply!, which the
# person confirms after seeing Import's summary.
#
# Text cells that a spreadsheet would run as a formula (=, +, -, @) are
# written with a leading apostrophe, which reading takes off again.
module TransactionsCsv
  HEADERS = [ "Date", "Payee", "Amount", "Filed as", "Category", "Account", "Note",
              "Bank description", "Status", "Transaction ID", "Account ID",
              "Slice note", "Bank total", "Receipt items" ].freeze
  FILED_AS_LABELS = { "category" => "Category", "income" => "Income", "transfer" => "Transfer", nil => "To sort" }.freeze
  FORMULA_START = /\A[=+\-@\t\r]/

  module_function

  def generate(budget, from:, to:, account: nil)
    scope = budget.bank_transactions.where(occurred_on: from..to).where.not(status: BankTransaction::VOID)
                  .includes(:bank_account, :income_source, slices: :category).order(:occurred_on, :occurred_at, :id)
    scope = scope.where(bank_account: account) if account
    # A byte-order mark, so Excel reads names like "Café" as UTF-8.
    "﻿" + CSV.generate(headers: HEADERS, write_headers: true) do |csv|
      scope.each do |transaction|
        slices = if transaction.filed_as == "category" && !transaction.cash?
                   transaction.slices.sort_by(&:position)
        else
                   []
        end
        (slices.empty? ? [ nil ] : slices).each { csv << row(transaction, _1) }
      end
    end
  end

  def row(transaction, slice = nil)
    category = slice ? slice.category : transaction.single_category
    [
      transaction.occurred_on.iso8601,
      text(transaction.counterparty_name.presence || transaction.bank_description),
      signed_amount(slice ? slice.amount_cents : transaction.amount_cents),
      FILED_AS_LABELS[transaction.filed_as],
      text((transaction.filed_as == "income" ? transaction.income_name : (category.name if transaction.filed_as == "category"))),
      text(transaction.bank_account&.label),
      text(transaction.note),
      text(transaction.bank_description),
      transaction.status,
      text(transaction.mercury_id),
      text((transaction.bank_account.mercury_id unless transaction.cash?)),
      text(slice&.note),
      (signed_amount(transaction.amount_cents) unless transaction.cash?),
      text(slice&.items&.to_json)
    ]
  end

  def filename(budget, from, to)
    "#{budget.name.parameterize.presence || 'budget'}-transactions-#{from.iso8601}-to-#{to.iso8601}.csv"
  end

  # "-1249.50", "20": a plain number that spreadsheets and tax software read.
  def signed_amount(cents)
    "#{'-' if cents.negative?}#{format('%.2f', cents.abs / 100.0)}"
  end

  def text(value)
    value = value.to_s
    value.match?(FORMULA_START) ? "'#{value}" : value.presence
  end

  # Reading a cell back: the formula guard's apostrophe comes off.
  def untext(value)
    value = value.to_s.strip
    value = value.delete_prefix("'") if value.start_with?("'") && value[1..].to_s.match?(FORMULA_START)
    value
  end

  # One import: read and checked when it's made, saved by apply!.
  class Import
    MAX_BYTES = 5.megabytes
    MAX_ROWS = 20_000
    REQUIRED = [ "Date", "Payee", "Amount" ].freeze
    STATUSES = %w[pending sent cancelled failed reversed blocked].freeze
    DATE_FORMATS = [ "%Y-%m-%d", "%m/%d/%Y", "%m/%d/%y", "%Y/%m/%d" ].freeze

    # What one row (or group of rows sharing an ID) will do. `kind` is
    # :change, :add_cash or :add_bank; `filing` is [filed_as, category name]
    # or nil for the tray; `slices` holds category/amount/note/items hashes.
    Change = Struct.new(:kind, :line, :transaction, :attributes, :filing, :slices, :description, keyword_init: true)

    class Unreadable < StandardError; end

    attr_reader :changes, :problems, :unchanged, :bank_details_kept, :new_categories

    # Raises Unreadable when the file as a whole can't be read; problems
    # with single rows are collected in `problems` instead ([line, message]).
    def initialize(budget, raw, by:)
      @budget = budget
      @by = by
      @changes = []
      @problems = []
      @unchanged = 0
      @bank_details_kept = 0
      @new_categories = []
      read(decode(raw))
    end

    def count(kind) = changes.count { _1.kind == kind }
    def anything? = changes.any?

    # Saves every change at once (or none, if one fails).
    def apply!
      ActiveRecord::Base.transaction do
        added = @new_categories.to_h { |name| [ name.downcase, @budget.all_categories.create!(name: name, plan_type: "amount", amount_cents: 0) ] }
        cash_account = (BankAccount.cash_for(@budget) if changes.any? { _1.kind == :add_cash })
        changes.each do |change|
          transaction = change.transaction || @budget.bank_transactions.new(
            change.kind == :add_cash ? { bank_account: cash_account, kind: "cash", status: "sent", entered_by: @by } : {}
          )
          # Read before unfile! lets go of a single slice.
          categories = added.merge(removed_categories(change.transaction), @categories)
          # A cash amount change has to pass through the tray: its one
          # category slice still holds the old amount until it is filed again.
          transaction.unfile! if transaction.cash? && change.attributes.key?(:amount_cents) && transaction.sorted?
          transaction.assign_attributes(change.attributes)
          transaction.save!
          if change.slices
            transaction.split!(slices: change.slices.map { |slice| slice.merge(category: categories.fetch(slice[:category].downcase)) }, by: @by) if slices_differ?(transaction, change.slices)
          else
            as, name = change.filing
            if as.nil?
              transaction.unfile! if transaction.sorted?
            elsif filing_differs?(transaction, change.filing)
              transaction.file!(as: as, category: (categories.fetch(name.downcase) if as == "category"),
                                income_from: (income_named(name) if as == "income"), by: @by)
            end
          end
        end
      end
      @budget.broadcast_refresh
      self
    end

    private

    def decode(raw)
      raise Unreadable, "That file is bigger than #{MAX_BYTES / 1.megabyte} MB." if raw.bytesize > MAX_BYTES

      text = raw.dup.force_encoding(Encoding::UTF_8)
      # Excel on Windows saves CSV in its own encoding, not UTF-8.
      text = raw.dup.force_encoding(Encoding::Windows_1252).encode(Encoding::UTF_8, invalid: :replace, undef: :replace) unless text.valid_encoding?
      text.delete_prefix("﻿")
    end

    def read(text)
      rows = CSV.parse(text, headers: true, skip_blanks: true)
      headers = rows.headers.compact.to_h { [ _1.to_s.strip.downcase, _1 ] }
      missing = REQUIRED.reject { headers.key?(_1.downcase) }
      raise Unreadable, "That file has no #{missing.to_sentence} #{'column'.pluralize(missing.size)}. " \
                        "Start from a downloaded spreadsheet to get the columns right." if missing.any?
      raise Unreadable, "That file has more than #{MAX_ROWS} rows. Split it up and import each part." if rows.size > MAX_ROWS

      @headers = headers
      @filing_columns = headers.key?("filed as") || headers.key?("category")
      # Which column holds a slice's part: Slice amount in older downloads.
      @part_column = if headers.key?("slice amount") then "Slice amount"
      elsif headers.key?("bank total") then "Amount"
      end
      ids = rows.map { cell(_1, "Transaction ID") }.compact_blank
      @known = @budget.bank_transactions.includes(:bank_account, :income_source, slices: :category).where(mercury_id: ids).index_by(&:mercury_id)
      @accounts = @budget.bank_accounts.where.not(account_type: "cash").index_by(&:mercury_id)
      @categories = @budget.categories.index_by { _1.name.downcase }

      row_groups(rows).each { |group| read_group(group) }
    rescue CSV::MalformedCSVError => error
      raise Unreadable, "That file isn't a spreadsheet we can read (#{error.message.sub(/\.\z/, '')})."
    end

    # Repeated IDs are slices, not accidental duplicates. Rows without an
    # ID are always separate new cash transactions.
    def row_groups(rows)
      groups = []
      by_id = {}
      rows.each.with_index(2) do |row, line|
        id = cell(row, "Transaction ID")
        group = if id.present?
                  by_id[id] ||= { id: id, rows: [], lines: [] }
        else
                  { id: nil, rows: [], lines: [] }.tap { groups << _1 }
        end
        group[:rows] << row
        group[:lines] << line
      end
      (groups + by_id.values).sort_by { _1[:lines].first }
    end

    def read_group(group)
      rows, lines, id = group.values_at(:rows, :lines, :id)
      existing = @known[id] if id.present?
      filings = rows.each_with_index.map { |row, index| read_filing(row, lines[index], existing) }
      return if filings.any? { _1 == :unreadable }

      read_parts(rows, id, existing) if @part_column == "Amount"

      # Several rows are a split. One row is read as slices only while it stays
      # under a category: downloads fill in Slice amount on every category
      # row, and moving one of those to Income or the tray is no split.
      in_category = filings.first.is_a?(Array) && filings.first.first == "category"
      split = rows.size > 1 || (in_category && slice_details?(rows.first))
      # One row can move a split to Income, Transfer or the tray, but can't
      # stand for all of its slices under a category.
      if existing&.split? && existing.filed_as == "category" && rows.size < 2 && (in_category || filings.first == :keep)
        return problem(lines.first, "is only one row for a transaction split into #{existing.slices.size} slices; " \
                                  "include every slice row with its #{@part_column || 'Amount'}")
      end
      if split
        if existing&.cash? || id.blank? || id&.start_with?("cash-")
          return problem(lines.first, "splits a cash transaction; cash can't be divided into slices")
        end
        return unless valid_slice_group?(group, filings)
      end

      filing = filings.first
      filing = [ existing.filed_as, existing.filed_as == "category" ? existing.single_category&.name : existing.income_name ] if filing == :keep && existing

      if existing
        previous_changes = changes.size
        read_existing(rows.first, lines.first, existing, filing)
        if split && changes.size == previous_changes
          @unchanged -= 1
          changes << Change.new(kind: :change, line: lines.first, transaction: existing, attributes: {}, filing: filing,
                                description: existing.payee)
        end
      elsif id.blank? || id.start_with?("cash-")
        read_new_cash(rows.first, lines.first, id, filing)
      else
        read_new_bank(rows.first, lines.first, id, filing)
      end
      return unless split

      change = changes.last
      return unless change && change.line == lines.first

      slices = read_slices(rows, lines, filings)
      unless slices
        changes.delete(change)
        return
      end

      change.slices = slices
      change.filing = [ "category", filings.first.last ]
      if change.transaction && change.attributes.empty? && !filing_differs?(change.transaction, change.filing) && !slices_differ?(change.transaction, slices)
        changes.delete(change)
        @unchanged += 1
        return
      end
      change.description = if change.transaction
                             describe_change(change.transaction, change.attributes, change.filing, slices)
      else
                             "#{change.description}, split into #{slices.size} slices"
      end
    end

    # Puts a new download's rows the way the rest of this class reads them,
    # as older downloads were: the part in Slice amount and the whole
    # charge in Amount. One row for a bank transaction is all of it, and the
    # bank's own total stands for one that's here already.
    def read_parts(rows, id, existing)
      return if id.blank? || id.start_with?("cash-") || existing&.cash?

      @headers["slice amount"] ||= "Slice amount"
      amount = @headers["amount"]
      known = TransactionsCsv.signed_amount(existing.amount_cents) if existing
      total = known || rows.filter_map { cell(_1, "Bank total").presence }.first
      rows.each do |row|
        row["Slice amount"] = rows.one? && known ? known : row[amount]
        row[amount] = cell(row, "Bank total").presence || total if rows.many?
      end
    end

    def valid_slice_group?(group, filings)
      rows, lines = group.values_at(:rows, :lines)
      unless filings.all? { _1.is_a?(Array) && _1.first == "category" }
        return problem(lines.first, "and the other rows with Transaction ID #{group[:id]} mix categories with Income, Transfer or To sort; " \
                                    "every slice must be filed under a category")
      end
      unless @part_column
        return problem(lines.first, "has split rows but no Bank total column; start from a downloaded spreadsheet")
      end
      if cell(rows.first, "Amount").blank?
        return problem(lines.first, "has split rows but no #{@part_column == 'Amount' ? 'Bank total' : 'Amount'}; put the whole charge there")
      end
      if rows.size > TransactionSlice::MAX_PER_TRANSACTION
        return problem(lines.first, "has more than #{TransactionSlice::MAX_PER_TRANSACTION} slices; a transaction can have at most that many")
      end
      if rows.drop(1).any? { |row| transaction_cells_differ?(row, rows.first) }
        return problem(lines.first, "and the other rows with Transaction ID #{group[:id]} have different dates, payees, amounts or accounts; " \
                                    "all slices must belong to the same transaction")
      end
      true
    end

    def transaction_cells_differ?(row, first)
      [ "Date", "Payee", "Amount", "Account", "Account ID", "Bank description", "Status", "Note" ].any? do |header|
        cell(row, header) != cell(first, header)
      end
    end

    def slice_details?(row)
      [ "Slice note", "Slice amount", "Receipt items" ].any? { cell(row, _1).present? }
    end

    def read_existing(row, line, transaction, filing)
      attributes = {}
      if transaction.cash?
        details = read_details(row, line, cash: true) or return
        attributes = details.reject { |key, value| transaction.public_send(key) == value }
      elsif bank_details_differ?(row, transaction)
        @bank_details_kept += 1
      end

      if attributes.empty? && !filing_differs?(transaction, filing) && !slices_differ?(transaction, nil)
        @unchanged += 1
      else
        changes << Change.new(kind: :change, line: line, transaction: transaction, attributes: attributes, filing: filing,
                              description: describe_change(transaction, attributes, filing))
      end
    end

    def read_new_cash(row, line, id, filing)
      details = read_details(row, line, cash: true) or return
      details[:mercury_id] = id.presence || "cash-#{SecureRandom.uuid}"
      change = Change.new(kind: :add_cash, line: line, attributes: details, filing: filing,
                          description: "#{details[:counterparty_name]}, #{Money.format(details[:amount_cents])} cash")
      changes << change
    end

    def read_new_bank(row, line, id, filing)
      account_id = cell(row, "Account ID")
      account = @accounts[account_id]
      unless account
        named = cell(row, "Account").presence || account_id.presence
        return problem(line, "is from a bank account that isn't connected to #{@budget.name}#{" (#{named})" if named}. " \
                             "Connect it on the Banks page, then import again")
      end

      details = read_details(row, line, cash: false) or return
      status = cell(row, "Status").to_s.downcase
      details.merge!(mercury_id: id, bank_account: account, status: STATUSES.include?(status) ? status : "sent",
                     bank_description: cell(row, "Bank description").to_s.first(200).presence,
                     posted_at: details[:occurred_at])
      change = Change.new(kind: :add_bank, line: line, attributes: details, filing: filing,
                          description: "#{details[:counterparty_name]}, #{Money.format(details[:amount_cents])}, #{account.label}")
      changes << change
    end

    # { occurred_on:, occurred_at:, counterparty_name:, amount_cents:, note: },
    # or nil (with a problem noted) if any of it can't be read.
    def read_details(row, line, cash:)
      date = read_date(cell(row, "Date"))
      return problem(line, "has a date we can't read (#{cell(row, 'Date').presence || 'blank'}); use 2026-12-31") unless date
      return problem(line, "is dated in the future") if date > Date.current
      return problem(line, "is dated before 2000") if date.year < 2000

      payee = cell(row, "Payee").squish
      return problem(line, "has no payee") if payee.blank?
      return problem(line, "has a payee longer than 200 characters") if payee.length > 200

      cents = read_amount(cell(row, "Amount"))
      return problem(line, "has an amount we can't read (#{cell(row, 'Amount').presence || 'blank'}); use -12.50 for money out") unless cents
      return problem(line, "is cash of $0") if cash && cents.zero?
      return problem(line, "has an amount that's too big") if cents.abs >= 100_000_000_00

      note = cell(row, "Note").presence
      return problem(line, "has a note longer than 500 characters") if note && note.length > 500

      noon = date.in_time_zone(@budget.zone || Time.zone).change(hour: 12)
      details = { occurred_on: date, counterparty_name: payee, amount_cents: cents, note: note }
      details[:occurred_at] = noon unless details_unchanged_date?(row, date)
      details
    end

    # [filed_as, category name], nil for the tray, or :unreadable (with a
    # problem noted).
    def read_filing(row, line, existing = nil)
      return :keep unless @filing_columns

      label = cell(row, "Filed as").downcase
      name = cell(row, "Category").squish
      as =
        case label
        when "category", "spending" then "category"
        when "income", "transfer" then label
        when "to sort", "" then (name.present? ? "category" : nil)
        else
          problem(line, "is filed as “#{cell(row, 'Filed as')}”; use Category, Income, Transfer or To sort")
          return :unreadable
        end
      return nil if as.nil?
      # An income it doesn't name (or a leftover category) leaves which one alone.
      return [ as, income_label(name) || (existing.income_name if existing&.filed_as == "income") ] if as == "income"
      return [ as, nil ] unless as == "category"
      if name.blank? || name.length > 60
        problem(line, name.blank? ? "is filed under Category but names no category" : "names a category longer than 60 characters")
        return :unreadable
      end

      # A removed category only answers for a transaction already under it;
      # anything else moving to that name gets a current one.
      unless @categories.key?(name.downcase) || removed_categories(existing).key?(name.downcase) || @new_categories.any? { _1.casecmp?(name) }
        @new_categories << name
      end
      [ as, name ]
    end

    # One hash per slice, in row order. By now (read_parts) Amount is the
    # whole charge and Slice amount the part under that row's category.
    def read_slices(rows, lines, filings)
      id = cell(rows.first, "Transaction ID")
      existing = @known[id] if id.present?
      total = if existing && !existing.cash?
                existing.amount_cents
      else
                read_amount(cell(rows.first, "Amount"))
      end
      slices = rows.each_with_index.map do |row, index|
        note = cell(row, "Slice note").presence
        if note && note.length > 500
          problem(lines[index], "has a slice note longer than 500 characters")
          return nil
        end
        cents = read_amount(cell(row, "Slice amount"))
        unless cents
          problem(lines[index], "has a slice amount we can't read (#{cell(row, 'Slice amount').presence || 'blank'}); use -12.50 for money out")
          return nil
        end
        if total.zero? ? !cents.zero? : !(cents * total).positive?
          problem(lines[index], "has a slice amount with a different sign from the transaction, or $0")
          return nil
        end
        items = read_items(row, lines[index])
        return nil unless items

        { category: filings[index].last, amount_cents: cents, note: note, items: items, position: index }
      end
      unless slices.sum { _1[:amount_cents] } == total
        return problem(lines.first, "and its other slices add up to #{Money.format(slices.sum { _1[:amount_cents] })}, " \
                                  "not the transaction's #{Money.format(total)}; every cent must be assigned once")
      end
      slices
    end

    def read_items(row, line)
      raw = cell(row, "Receipt items")
      return [] if raw.blank?

      items = JSON.parse(raw)
      unless items.is_a?(Array)
        return problem(line, "has Receipt items that aren't a JSON list; use [{\"name\":\"Milk\"}]")
      end
      if items.size > TransactionSlice::MAX_ITEMS
        return problem(line, "has more than #{TransactionSlice::MAX_ITEMS} receipt items; keep at most that many")
      end
      items.each_with_index do |item, index|
        valid = item.is_a?(Hash) && item.keys.all? { %w[name amount_cents].include?(_1) } &&
                item["name"].is_a?(String) && item["name"].present? && item["name"].length <= 200 &&
                (item.key?("amount_cents") ? item["amount_cents"].nil? ||
                  (item["amount_cents"].is_a?(Integer) && item["amount_cents"].abs < 100_000_000_00) : true)
        unless valid
          return problem(line, "has an invalid receipt item #{index + 1}; each item needs a name and may have an amount_cents number")
        end
      end
      items
    rescue JSON::ParserError
      problem(line, "has Receipt items that aren't valid JSON; use [{\"name\":\"Milk\",\"amount_cents\":250}]")
    end

    def slices_differ?(transaction, slices)
      return false unless slices
      return true if transaction.slices.empty?

      current = transaction.slices.sort_by(&:position)
      return true unless current.size == slices.size

      current.each_with_index.any? do |slice, index|
        incoming = slices[index]
        !slice.category&.name.to_s.casecmp?(incoming[:category]) || slice.amount_cents != incoming[:amount_cents] ||
          slice.note != incoming[:note] || slice.items != incoming[:items]
      end
    end

    def filing_differs?(transaction, filing)
      as, name = filing
      return transaction.filed_as.present? if as.nil?
      return true unless transaction.filed_as == as
      return false if as == "category" && transaction.split?
      return name.present? && !transaction.income_name.to_s.casecmp?(name) if as == "income"
      as == "category" && !transaction.single_category&.name.to_s.casecmp?(name)
    end

    # The income called that, as BankTransaction#file! takes it, or nil.
    def income_named(name)
      return if name.blank?

      @budget.income_sources.find { _1.name.casecmp?(name) } || (:other if name.casecmp?("Other income"))
    end

    def income_label(name)
      found = income_named(name)
      found == :other ? "Other income" : found&.name
    end

    def bank_details_differ?(row, transaction)
      date = read_date(cell(row, "Date"))
      cents = read_amount(cell(row, "Amount"))
      payee = cell(row, "Payee").squish
      (date && date != transaction.occurred_on) || (cents && cents != transaction.amount_cents) ||
        (payee.present? && payee != (transaction.counterparty_name.presence || transaction.bank_description).to_s)
    end

    # A changed date gets a new time of day (noon); an unchanged one keeps
    # the one it has.
    def details_unchanged_date?(row, date)
      transaction = @known[cell(row, "Transaction ID")]
      transaction && transaction.occurred_on == date
    end

    def describe_change(transaction, attributes, filing, slices = nil)
      parts = []
      parts << "#{transaction.filing_label || 'To sort'} → #{filing_text(filing)}" if transaction && filing_differs?(transaction, filing)
      parts << "split into #{slices.size} slices" if slices && transaction && slices_differ?(transaction, slices)
      parts << "date" if attributes.key?(:occurred_on)
      parts << "payee" if attributes.key?(:counterparty_name)
      parts << "amount" if attributes.key?(:amount_cents)
      parts << "note" if attributes.key?(:note)
      "#{transaction&.payee || 'New transaction'}: #{parts.join(', ')}"
    end

    def filing_text(filing)
      as, name = filing
      as.nil? ? "To sort" : (name || as.capitalize)
    end

    # { "gifts" => Category } for the removed categories this transaction is
    # already under, so an old slice comes back as it was.
    def removed_categories(transaction)
      return {} unless transaction

      transaction.slices.filter_map(&:category).select(&:archived_at).index_by { _1.name.downcase }
    end

    def read_date(text)
      text = text.to_s.strip
      DATE_FORMATS.each do |format|
        date = Date.strptime(text, format)
        return date if date.year >= 1000
      rescue Date::Error
        next
      end
      nil
    end

    # "-12.50", "($12.50)", "-$1,249.50", "$-5", "20" → cents, signed.
    def read_amount(text)
      text = text.to_s.strip
      negative = text.match?(/\A\(.*\)\z/) || text.include?("-")
      cents = Money.parse(text.delete("()-"))
      cents && (negative ? -cents : cents)
    end

    def cell(row, header)
      key = @headers[header.downcase]
      key ? TransactionsCsv.untext(row[key]) : ""
    end

    def problem(line, message)
      @problems << [ line, "Row #{line} #{message}." ]
      nil
    end
  end
end
