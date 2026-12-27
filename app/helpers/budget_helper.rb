module BudgetHelper
  # "at 3:40 PM", "tomorrow at 1:10 AM", or "Dec 6 at 9:00 AM", in the
  # budget's time zone (set for the request by ApplicationController).
  def refresh_time(time)
    return "now" if time.nil? || time <= Time.current

    local = time.in_time_zone
    clock = local.strftime("%-l:%M %p")
    if local.to_date == Date.current then "at #{clock}"
    elsif local.to_date == Date.current + 1 then "tomorrow at #{clock}"
    else "#{local.strftime('%b %-d')} at #{clock}"
    end
  end

  # "Updated 25 minutes ago" for the refresh line.
  def synced_text(budget)
    budget.synced_at ? "Updated #{time_ago_in_words(budget.synced_at)} ago" : "Not read from the bank yet"
  end

  # "Balance $4,823.17", or a card's "Owed $842.11" (kept as negative);
  # someone who has paid too much is owed by the card.
  def balance_text(account)
    cents = account.current_balance_cents
    return "Balance #{money(cents)}" unless account.credit?

    cents.positive? ? "#{money(cents)} in your favor" : "Owed #{money(cents, abs: true)}"
  end

  # What the Refresh button says, or why it's resting.
  def refresh_hint(refresh)
    if refresh.running?
      "Refreshing now…"
    elsif refresh.early_available?
      "Next automatic refresh #{refresh_time(refresh.next_automatic_at)}. You can refresh once before then."
    else
      "Next refresh is automatic, #{refresh_time(refresh.next_automatic_at)}. You've used this round's early one."
    end
  end

  # "$40 a month", "10% of income" or "$900 every 6 months" ("carried over"
  # added when what's left carries).
  def plan_text(category)
    text =
      if category.percent?
        "#{number_with_precision(category.percent, precision: 2, strip_insignificant_zeros: true)}% of income#{', rounded up to $5' if category.round_up?}"
      elsif category.bill?
        "#{money(category.amount_cents)} #{category.every_label.downcase}"
      else
        "#{money(category.amount_cents)} a month"
      end
    category.carry_over? && !category.bill? ? "#{text}, what's left carries over" : text
  end

  # A bill's due month, from a month's point of view: "due in March", "due
  # this month", or "was due in June" (not paid yet).
  def due_text(line, month)
    due = line.due_on
    if due == month then "due this month"
    elsif due < month then "was due in #{due.strftime('%B')}"
    else "due in #{due.strftime('%B')}#{" #{due.year}" if Category.months_between(month, due) >= 12}"
    end
  end

  # What a category has left in a month, in one wording everywhere: "$150
  # left", a bill's "$450 set aside", or "$20 over".
  def left_text(line)
    return "#{money(-line.left_cents)} over" if line.over?

    "#{money(line.left_cents)} #{line.category.bill? ? 'set aside' : 'left'}"
  end

  # Where a carrying category's money came from: "$100 this month + $50
  # carried", or for a bill "$150 this month · $900 due in March".
  def carried_text(line, month)
    share = "#{money(line.planned_cents)} this month"
    share += " (trimmed from #{money(line.wanted_cents)})" if line.trimmed?
    if line.category.bill?
      "#{share} · #{money(line.category.amount_cents)} #{due_text(line, month)}"
    elsif line.carried_cents.negative?
      "#{share} − #{money(-line.carried_cents)} overspent before"
    else
      "#{share} + #{money(line.carried_cents)} carried"
    end
  end

  # The Plan page's line under a category: its plan, a lean month's trim,
  # and what carried in. Nothing for a plain set amount.
  def plan_meta(line, month)
    category = line.category
    parts = []
    parts << plan_text(category) if category.percent? || category.bill?
    parts << due_text(line, month).sub(/\Adue in /, "due ") if category.bill?
    if category.bill?
      parts << "#{money(line.carried_cents)} set aside" if line.carried_cents.positive?
      parts << "#{money(-line.carried_cents)} to make up" if line.carried_cents.negative?
    elsif line.carried_cents.positive?
      parts << "#{money(line.carried_cents)} carried from last month"
    elsif line.carried_cents.negative?
      parts << "#{money(-line.carried_cents)} overspent last month"
    end
    parts
  end

  # "$2,850 every two weeks", or for income that varies, what it plans on.
  def income_source_text(source)
    if source.counts_on_nothing?
      "Nothing to count on · adds to the month when it comes in"
    elsif source.follows_last_month?
      "It varies · plans on what came in the month before"
    elsif source.varies?
      "It varies · counts on #{money(source.amount_cents)} a month"
    else
      "#{money(source.amount_cents)} #{source.frequency_label.downcase}"
    end
  end

  # A lean month's trim, on a category: "Only $120 of $400 fits this month".
  def trimmed_text(line)
    if line.planned_cents.zero?
      "Doesn't fit this month (#{money(line.wanted_cents)} planned)"
    else
      "Only #{money(line.planned_cents)} of #{money(line.wanted_cents)} fits this month"
    end
  end

  # Month links keep whatever else is in the query (account filter, say).
  def month_param(month) = month.strftime("%Y-%m")

  # The month for a plan link, or nil for this month (what they mean without one).
  def month_key(month) = (month_param(month) unless month == Date.current.beginning_of_month)

  # "April", or "April 2027" in another year.
  def month_name(month) = month.strftime(month.year == Date.current.year ? "%B" : "%B %Y")

  # On something a month has of its own.
  def own_plan_chip(item)
    tag.span("Just #{item.plan_month.strftime('%B')}", class: "status-chip status-planned") if item.own_plan?
  end

  # ["Gifts", "no Kids", "its income"]: what a month has of its own.
  def plan_own_names(plan)
    names = plan.own_changes.map { |change| change.off? ? "no #{change.item.name}" : change.item.name }
    plan.set_by_hand ? names + [ "its income" ] : names
  end

  # What a change to the plan did: "$900 a month, was $800 a month".
  def plan_change_text(timeline, change)
    now, was = timeline.after(change), timeline.before(change)
    return "Not in the plan" if now.nil?
    return "Added: #{plan_item_text(now)}" if was.nil?

    texts = [ now, was ].map { |item| plan_item_text(item).delete_suffix(", must pay") }
    texts = [ now, was ].map { |item| plan_item_text(item) } if texts.uniq.one?
    texts.uniq.one? ? texts.first : "#{texts.first}, was #{texts.last}"
  end

  def plan_item_text(item)
    item.is_a?(Category) ? "#{plan_text(item)}#{', must pay' if item.essential?}" : income_source_text(item)
  end

  # A part's categories: the plan's, and the part's own if it isn't in the
  # plan now, so changing something else doesn't move old spending.
  def split_category_options(selected)
    other = @other_categories[selected.to_i]
    choices = @categories.map { [ _1.name, _1.id ] }
    choices << [ "#{other.name} (not in the plan)", other.id ] if other
    options_for_select(choices, selected.to_i)
  end

  # The choices in a "File under" menu for something from `date`: [label,
  # value]. `selected` stays on the list whatever it is.
  def filing_choices(date, selected = nil)
    timeline = current_budget.timeline
    keep = [ selected.to_s[/\d+\z/].to_i ]
    choices = timeline.categories_for(date, keep: selected.to_s.start_with?("category") ? keep : []).map { |category| [ category.name, "category-#{category.id}" ] }
    choices += timeline.income_sources_for(date, keep: selected.to_s.start_with?("income") ? keep : []).map { |source| [ "Income: #{source.name}", "income-#{source.id}" ] }
    choices << [ "Income", "income" ] if selected == "income"
    choices + [ [ "Other income (a gift, say)", "income-other" ], [ "Transfer between accounts", "transfer" ] ]
  end

  # The time zone menu: US zones first, then the rest, as time_zone_select
  # lays them out, but labelled by name alone ("Central Time (US & Canada)")
  # so a phone doesn't cut "(GMT-06:00) Central Time (US & Cana…" short.
  # The value is the zone's name, as before.
  def time_zone_options(selected)
    us = ActiveSupport::TimeZone.us_zones
    names = ->(zones) { zones.map { [ _1.name, _1.name ] } }
    safe_join([
      options_for_select(names.(us), selected),
      tag.option("-------------", value: "", disabled: true),
      options_for_select(names.(ActiveSupport::TimeZone.all - us), selected)
    ])
  end
end
