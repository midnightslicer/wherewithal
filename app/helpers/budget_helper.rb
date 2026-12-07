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
    budget.synced_at ? "Updated #{time_ago_in_words(budget.synced_at)} ago" : "Not read from Mercury yet"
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

  # "$40 a month" or "10% of income".
  def plan_text(category)
    if category.percent?
      "#{number_with_precision(category.percent, precision: 2, strip_insignificant_zeros: true)}% of income"
    else
      "#{money(category.amount_cents)} a month"
    end
  end

  # "$2,850 every two weeks", or for income that varies, what it plans on.
  def income_source_text(source)
    if source.follows_last_month?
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

  # The choices in a transaction's "File under" menu: [label, value].
  def filing_choices(categories)
    choices = categories.map { |category| [ category.name, "category-#{category.id}" ] }
    choices + [ [ "Income", "income" ], [ "Transfer between our accounts", "transfer" ] ]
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
