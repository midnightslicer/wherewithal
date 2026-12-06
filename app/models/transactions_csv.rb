require "csv"

# A budget's transactions as a spreadsheet (CSV), and back.
#
# Out: one row per transaction between two dates (optionally one account),
# for tax software, a printout, or editing in a spreadsheet. Cancelled and
# failed ones are left out: they never moved money.
#
# In (Import): the same columns. Each row is matched on its Transaction ID:
#   - one already here is changed: where it's filed (any transaction), and
#     for cash also its date, payee, amount and note (bank details are the
#     bank's: Mercury's next refresh would put them back);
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
              "Bank description", "Status", "Transaction ID", "Account ID" ].freeze
  FILED_AS_LABELS = { "category" => "Category", "income" => "Income", "transfer" => "Transfer", nil => "To sort" }.freeze
  FORMULA_START = /\A[=+\-@\t\r]/

  module_function

  def generate(budget, from:, to:, account: nil)
    scope = budget.bank_transactions.where(occurred_on: from..to).where.not(status: BankTransaction::VOID)
                  .includes(:bank_account, :category).order(:occurred_on, :occurred_at, :id)
    scope = scope.where(bank_account: account) if account
    # A byte-order mark, so Excel reads names like "Café" as UTF-8.
    "﻿" + CSV.generate(headers: HEADERS, write_headers: true) do |csv|
      scope.each { csv << row(_1) }
    end
  end

  def row(transaction)
    [
      transaction.occurred_on.iso8601,
      text(transaction.counterparty_name.presence || transaction.bank_description),
      signed_amount(transaction.amount_cents),
      FILED_AS_LABELS[transaction.filed_as],
      text((transaction.filing_label if transaction.filed_as == "category")),
      text(transaction.bank_account&.label),
      text(transaction.note),
      text(transaction.bank_description),
      transaction.status,
      text(transaction.mercury_id),
      text((transaction.bank_account.mercury_id unless transaction.cash?))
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

    # What one row will do. `kind` is :change, :add_cash or :add_bank;
    # `filing` is [filed_as, category name] or nil for the tray.
    Change = Struct.new(:kind, :line, :transaction, :attributes, :filing, :description, keyword_init: true)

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
        categories = category_lookup(create: true)
        cash_account = (BankAccount.cash_for(@budget) if changes.any? { _1.kind == :add_cash })
        changes.each do |change|
          transaction = change.transaction || @budget.bank_transactions.new(
            change.kind == :add_cash ? { bank_account: cash_account, kind: "cash", status: "sent", entered_by: @by } : {}
          )
          transaction.assign_attributes(change.attributes)
          transaction.save!
          as, name = change.filing
          if as.nil?
            transaction.unfile! if transaction.sorted?
          elsif filing_differs?(transaction, change.filing)
            transaction.file!(as: as, category: (categories.fetch(name.downcase) if as == "category"), by: @by)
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
      ids = rows.map { cell(_1, "Transaction ID") }.compact_blank
      @known = @budget.bank_transactions.includes(:bank_account, :category).where(mercury_id: ids).index_by(&:mercury_id)
      @accounts = @budget.bank_accounts.where.not(account_type: "cash").index_by(&:mercury_id)
      @categories = category_lookup(create: false)
      seen = Set.new

      rows.each.with_index(2) do |row, line| # line 1 is the header
        id = cell(row, "Transaction ID")
        if id.present? && !seen.add?(id)
          problem(line, "appears twice in the file (#{id}); only the first was used")
          next
        end
        read_row(row, line, id)
      end
    rescue CSV::MalformedCSVError => error
      raise Unreadable, "That file isn't a spreadsheet we can read (#{error.message.sub(/\.\z/, '')})."
    end

    def read_row(row, line, id)
      # Without Filed as or Category columns, filing isn't being changed.
      filing = @filing_columns ? read_filing(row, line) : :keep
      return if filing == :unreadable

      existing = @known[id] if id.present?
      filing = (existing&.filed_as && [ existing.filed_as, existing.category&.name ]) if filing == :keep

      if existing
        read_existing(row, line, existing, filing)
      elsif id.blank? || id.start_with?("cash-")
        read_new_cash(row, line, id, filing)
      else
        read_new_bank(row, line, id, filing)
      end
    end

    def read_existing(row, line, transaction, filing)
      attributes = {}
      if transaction.cash?
        details = read_details(row, line, cash: true) or return
        attributes = details.reject { |key, value| transaction.public_send(key) == value }
      elsif bank_details_differ?(row, transaction)
        @bank_details_kept += 1
      end

      if attributes.empty? && !filing_differs?(transaction, filing)
        @unchanged += 1
      else
        changes << Change.new(kind: :change, line: line, transaction: transaction, attributes: attributes, filing: filing,
                              description: describe_change(transaction, attributes, filing))
      end
    end

    def read_new_cash(row, line, id, filing)
      details = read_details(row, line, cash: true) or return
      details[:mercury_id] = id.presence || "cash-#{SecureRandom.uuid}"
      changes << Change.new(kind: :add_cash, line: line, attributes: details, filing: filing,
                            description: "#{details[:counterparty_name]}, #{Money.format(details[:amount_cents])} cash")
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
      changes << Change.new(kind: :add_bank, line: line, attributes: details, filing: filing,
                            description: "#{details[:counterparty_name]}, #{Money.format(details[:amount_cents])}, #{account.label}")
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
    def read_filing(row, line)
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
      return [ as, nil ] unless as == "category"
      if name.blank? || name.length > 60
        problem(line, name.blank? ? "is filed under Category but names no category" : "names a category longer than 60 characters")
        return :unreadable
      end

      unless @categories.key?(name.downcase) || @new_categories.any? { _1.casecmp?(name) }
        @new_categories << name
      end
      [ as, name ]
    end

    def filing_differs?(transaction, filing)
      as, name = filing
      return transaction.filed_as.present? if as.nil?
      return true unless transaction.filed_as == as
      as == "category" && !transaction.category&.name.to_s.casecmp?(name)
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

    def describe_change(transaction, attributes, filing)
      parts = []
      parts << "#{transaction.filing_label || 'To sort'} → #{filing_text(filing)}" if filing_differs?(transaction, filing)
      parts << "date" if attributes.key?(:occurred_on)
      parts << "payee" if attributes.key?(:counterparty_name)
      parts << "amount" if attributes.key?(:amount_cents)
      parts << "note" if attributes.key?(:note)
      "#{transaction.payee}: #{parts.join(', ')}"
    end

    def filing_text(filing)
      as, name = filing
      as.nil? ? "To sort" : (name || as.capitalize)
    end

    # { "groceries" => Category } for the budget's categories, and with
    # create:, the new ones made too.
    def category_lookup(create:)
      lookup = @budget.categories.index_by { _1.name.downcase }
      return lookup unless create

      @new_categories.each do |name|
        lookup[name.downcase] ||= @budget.all_categories.create!(name: name, plan_type: "amount", amount_cents: 0)
      end
      lookup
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
