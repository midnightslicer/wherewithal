# One category's or income source's changes (PlanChange), and which of them
# stands in a month: the month's own if it has one, or the latest from
# that month or before.
class PlanHistory
  def initialize(changes)
    own, @onward = changes.sort_by(&:month).partition(&:only_month?)
    @own = own.index_by(&:month)
  end

  def at(month) = @own[month] || onward_at(month)
  def own_at(month) = @own[month]
  def onward_at(month) = @onward.reverse_each.find { |change| change.month <= month }

  # The next change after a month, which stands from then whatever is
  # changed before it.
  def next_after(month) = @onward.find { |change| change.month > month }

  def on?(month)
    change = at(month)
    change.present? && !change.off?
  end

  # What to go by in a month before the first one: how it started.
  def first = @onward.first || @own.values.min_by(&:month)
end
