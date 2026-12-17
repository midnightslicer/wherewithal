# Activity > Spreadsheet: the budget's transactions as a CSV between two
# dates (for tax software, printing, or editing), and bringing one back in
# (TransactionsCsv::Import). An import is read and summarised first; the
# file waits in tmp/imports until it's confirmed (or for an hour).
class SpreadsheetsController < ApplicationController
  include BudgetScoped

  DIR = Rails.root.join("tmp/imports")
  KEEP_FOR = 1.hour

  rate_limit to: 20, within: 10.minutes, only: [ :preview, :import ], with: -> {
    redirect_to spreadsheet_path, alert: "That's a lot of imports at once. Wait a few minutes and try again.", status: :see_other
  }

  def show
    load_page
  end

  # GET /activity/spreadsheet/download?from=2026-01-01&to=2026-12-31[&account=id]
  def download
    from, to = dates
    return redirect_to(spreadsheet_path, alert: "Choose a start and an end date. Nothing was downloaded.") unless from && to
    return redirect_to(spreadsheet_path, alert: "The start date is after the end date. Nothing was downloaded.") if from > to

    account = current_budget.bank_accounts.find_by(id: params[:account]) if params[:account].present?
    response.headers["Cache-Control"] = "no-store" # money: never kept in a shared cache
    send_data TransactionsCsv.generate(current_budget, from: from, to: to, account: account),
              filename: TransactionsCsv.filename(current_budget, from, to), type: "text/csv; charset=utf-8", disposition: "attachment"
  end

  # POST /activity/spreadsheet/preview: what importing this file would do.
  def preview
    file = params[:file]
    return redirect_to(spreadsheet_path, alert: "Choose a CSV file to import.", status: :see_other) unless file.respond_to?(:read)
    if file.size > TransactionsCsv::Import::MAX_BYTES
      return redirect_to(spreadsheet_path, alert: "That file is bigger than #{TransactionsCsv::Import::MAX_BYTES / 1.megabyte} MB. Nothing was imported.", status: :see_other)
    end

    raw = file.read
    @import = TransactionsCsv::Import.new(current_budget, raw, by: current_user)
    discard_waiting_file
    if @import.anything?
      session[:spreadsheet_import] = { "file" => keep(raw), "budget_id" => current_budget.id, "at" => Time.current.to_i }
    end
    @filename = file.original_filename.to_s.first(120)
    render :preview
  rescue TransactionsCsv::Import::Unreadable => error
    redirect_to spreadsheet_path, alert: "#{error.message} Nothing was imported.", status: :see_other
  end

  # POST /activity/spreadsheet/import: does what the preview showed.
  def import
    waiting = session.delete(:spreadsheet_import)
    path = waiting_path(waiting)
    unless path && waiting["budget_id"] == current_budget.id && Time.at(waiting["at"].to_i) > KEEP_FOR.ago && File.exist?(path)
      File.delete(path) if path && File.exist?(path)
      return redirect_to(spreadsheet_path, alert: "That import timed out or was for another budget. Choose the file again. Nothing was imported.", status: :see_other)
    end

    raw = File.binread(path)
    File.delete(path)
    import = TransactionsCsv::Import.new(current_budget, raw, by: current_user).apply!
    tell_others(import)
    redirect_to bank_transactions_path, notice: summary(import), status: :see_other
  rescue TransactionsCsv::Import::Unreadable, ActiveRecord::RecordInvalid => error
    redirect_to spreadsheet_path, alert: "The import stopped: #{error.message.sub(/\.\z/, '')}. Nothing was imported.", status: :see_other
  end

  private

  def load_page
    @accounts = current_budget.bank_accounts.in_display_order.to_a
    # The date chips link back here with their dates filled in.
    from, to = dates
    @from = from || Date.current.beginning_of_year
    @to = to || Date.current
  end

  def dates
    [ params[:from], params[:to] ].map { Date.iso8601(_1.to_s) rescue nil }
  end

  # The file, saved under a random name only the session knows.
  def keep(raw)
    FileUtils.mkdir_p(DIR)
    Dir.glob(DIR.join("*.csv")).each do |old|
      File.delete(old) if File.mtime(old) < KEEP_FOR.ago
    rescue Errno::ENOENT
      # Another request cleaned up this file after the directory was listed.
      next
    end
    name = SecureRandom.hex(16)
    File.binwrite(DIR.join("#{name}.csv"), raw)
    name
  end

  def waiting_path(waiting)
    name = waiting.is_a?(Hash) ? waiting["file"].to_s : ""
    DIR.join("#{name}.csv").to_s if name.match?(/\A\h{32}\z/)
  end

  # A second preview replaces the first one's file.
  def discard_waiting_file
    path = waiting_path(session.delete(:spreadsheet_import))
    File.delete(path) if path && File.exist?(path)
  end

  def summary(import)
    parts = []
    parts << "changed #{helpers.pluralize(import.count(:change), 'transaction')}" if import.count(:change).positive?
    parts << "added #{helpers.pluralize(import.count(:add_cash), 'cash transaction')}" if import.count(:add_cash).positive?
    parts << "added #{helpers.pluralize(import.count(:add_bank), 'bank transaction')}" if import.count(:add_bank).positive?
    parts << "made #{helpers.pluralize(import.new_categories.size, 'category', plural: 'categories')} (#{import.new_categories.to_sentence})" if import.new_categories.any?
    "Imported: #{parts.to_sentence}."
  end

  def tell_others(import)
    current_budget.notify_members(except: current_user, category: "budget_changes", path: "/activity", tag: "import-#{current_budget.id}",
                                  title: "#{current_user.display_name} imported a spreadsheet into #{current_budget.name}: #{summary(import).delete_prefix('Imported: ')}")
  end
end
