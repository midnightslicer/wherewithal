# What was filed as income in some months, by where it came from: each
# income source, "other", or nowhere in particular (filed before there was
# a choice). Read together in one query for all the months.
class IncomeReceived
  def initialize(budget, months)
    @budget = budget
    @months = months.map { |month| month.to_date.beginning_of_month }
  end

  def from(source, month) = sum(month) { |id, _other| id == source.id }
  def other(month) = sum(month) { |_id, other| other }
  def unnamed(month) = sum(month) { |id, other| id.nil? && !other }
  def source_ids(month) = by_month.fetch(month.strftime("%Y-%m"), []).filter_map(&:first).uniq
  def total(month) = sum(month) { true }

  # The bank reaches back to that month, so nothing in it means nothing came in.
  def history?(month)
    @first = @budget.bank_transactions.counted.minimum(:occurred_on) unless defined?(@first)
    @first.present? && @first <= month.end_of_month
  end

  private

  def sum(month)
    by_month.fetch(month.strftime("%Y-%m"), []).sum { |id, other, cents| yield(id, other) ? cents : 0 }
  end

  # "2026-12" => [[source id, other?, cents], …]
  def by_month
    @by_month ||= @months.empty? ? {} :
      @budget.bank_transactions.counted.where(filed_as: "income", occurred_on: @months.min..@months.max.end_of_month)
             .group(Arel.sql("strftime('%Y-%m', occurred_on)"), :income_source_id, :other_income).sum(:amount_cents)
             .map { |(month, id, other), cents| [ month, [ id, other, cents ] ] }.group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end
end
