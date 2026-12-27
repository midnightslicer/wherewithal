# Pages that show or change the plan for a month: ?month=2027-04, or this
# month. How far a change reaches is one checkbox, "Just for April"
# (`applies`: "only"), ticked to start with in a month to come. A month
# that's over only ever changes by itself.
module PlanMonth
  extend ActiveSupport::Concern

  # Either way of today: plenty, and keeps junk months out.
  REACH = 24

  included do
    before_action :set_plan_month
    helper_method :month_page_path
  end

  private

  def set_plan_month
    @month = params[:month].present? ? Date.strptime(params[:month].to_s, "%Y-%m") : Date.current.beginning_of_month
    not_found unless (Date.current << REACH..Date.current >> REACH).cover?(@month)
  rescue Date::Error
    not_found
  end

  def past_month? = @month < Date.current.beginning_of_month
  def future_month? = @month > Date.current

  # What a change to `item` reaches, as Planned#applies= takes it.
  def applies_param
    if past_month? then "only"
    elsif params.key?(:applies) then params[:applies] == "only" ? "only" : "on"
    elsif future_month? then "only"
    end
  end

  # For a notice: nothing for the everyday case, this month on.
  def applies_text(item)
    if item.applies == "only" then ", just for #{helpers.month_name(@month)}"
    elsif future_month? then ", from #{helpers.month_name(@month)} on"
    end
  end

  def back_to_plan(anchor: nil)
    plan_path(month: helpers.month_key(@month), anchor: anchor)
  end

  # Where a month is looked at: a month to come has nothing to sort yet, so
  # it's the Plan page.
  def month_page_path(month)
    month > Date.current ? plan_path(month: helpers.month_param(month)) : root_path(month: helpers.month_param(month))
  end
end
