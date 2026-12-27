# A budget's whole plan, every month of it, in three queries: its
# categories, its income sources and all their changes. `categories(month)`
# are the ones in that month's plan, each as it's planned that month.
#
# Read fresh each time it's made (Budget#timeline), so it's never behind a
# change; a MonthPlan keeps one for as long as it lasts.
class PlanTimeline
  attr_reader :budget

  def initialize(budget)
    @budget = budget
    @versions = {}
  end

  def categories(month) = in_plan(category_rows, month)
  def income_sources(month) = in_plan(source_rows, month)

  # A category or source as it's planned in a month; as it last was (or
  # started), and not `on_plan?`, when it isn't in that month's plan.
  def version(item, month)
    @versions[[ item.class, item.id, month ]] ||= build(row(item), month)
  end

  def category(id, month) = (found = category_rows.find { _1.id == id }) && version(found, month)
  def income_source(id, month) = (found = source_rows.find { _1.id == id }) && version(found, month)

  def on?(item, month) = history(item).on?(month.beginning_of_month)

  # Where something from `date` can be filed: what was in its month's plan,
  # or is in this month's. `keep`: ids to list whatever they are.
  def categories_for(date, keep: []) = for_filing(category_rows, date, keep)
  def income_sources_for(date, keep: []) = for_filing(source_rows, date, keep)

  # What a month has of its own.
  def own_changes(month) = sort(changes.select { |change| change.only_month? && change.month == month })

  # Changes to the plan itself from a month on, soonest first. Not the
  # budget's first month: that's the plan being made.
  def onward_changes(from)
    first = changes.map(&:month).min
    sort(changes.select { |change| !change.only_month? && change.month >= from && change.month > first })
  end

  # The item as a change has it, and as it was before (nil: not in the plan).
  def after(change) = (settled(change) unless change.off?)

  def before(change)
    was = change.before(history(change))
    settled(was) if was && !was.off?
  end

  private

  def in_plan(rows, month) = rows.map { |item| version(item, month) }.select(&:on_plan?)

  def for_filing(rows, date, keep)
    months = [ date.to_date.beginning_of_month, Date.current.beginning_of_month ].uniq
    rows.select { |item| keep.include?(item.id) || months.any? { |month| on?(item, month) } }
  end

  # In order, each with its item to hand.
  def sort(list)
    list.each { |change| change.association(:item).target = row(change) }
        .sort_by { |change| [ change.month, change.item_type, change.item.position, change.item_id ] }
  end

  def category_rows = @category_rows ||= budget.categories.reload.to_a
  def source_rows = @source_rows ||= budget.income_sources.reload.to_a
  def changes = @changes ||= budget.plan_changes.reload.to_a

  def key(thing) = thing.is_a?(PlanChange) ? [ thing.item_type, thing.item_id ] : [ thing.class.name, thing.id ]
  def row(thing) = (@rows ||= (category_rows + source_rows).index_by { |item| key(item) })[key(thing)]

  def history(thing)
    @histories ||= changes.group_by { |change| key(change) }.transform_values { |list| PlanHistory.new(list) }
    @histories[key(thing)] || PlanHistory.new([])
  end

  def build(item, month)
    copy(item).tap { |version| version.settle_on(history(item), month) }
  end

  def settled(change)
    copy(row(change)).tap { |version| version.settle_on(PlanHistory.new([ change ]), change.month) }
  end

  # Its own object, so one month's settings never leak into another's.
  def copy(item)
    item.class.instantiate(item.attributes_before_type_cast.slice(*item.class.column_names)).tap do |version|
      version.association(:budget).target = budget
    end
  end
end
