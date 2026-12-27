# What a category or an income source is planned at, from a month on or for
# one month alone (`only_month`). The plan is these rows and nothing else: a
# month is worked out by reading them (PlanHistory), never copied, so
# something added in January is in April too, whatever April has of its own.
#
# `settings` is everything about the item that month (Planned), not just
# what differs: April's own $900 stays $900 when the plan moves. `off` is
# "not in the plan": from that month on, or left out of that one.
#
# One row for each item, month and reach, so changing December twice is one
# change, and undoing it goes back to what it was before December.
class PlanChange < ApplicationRecord
  include RefreshesBudget

  belongs_to :budget
  belongs_to :item, polymorphic: true

  validates :month, presence: true, uniqueness: { scope: [ :item_type, :item_id, :only_month ] }

  normalizes :month, with: ->(month) { month.to_date.beginning_of_month }

  scope :own, ->(month) { where(only_month: true, month: month) }

  # Writes one down. A change from a month on takes that month's own one
  # with it: what was just saved is what it shows. One that changes nothing
  # (April put back to the plan's $50 by hand) isn't kept.
  def self.put(item, month:, only:, settings:, off: false)
    transaction do
      month = month.beginning_of_month
      item.plan_changes.own(month).destroy_all unless only
      change = item.plan_changes.find_or_initialize_by(month: month, only_month: only)
      change.update!(budget: item.budget, settings: settings, off: off)
      change.destroy! if change.pointless?
    end
  end

  # What it's a change from: the plan that month without it (nil: the item
  # wasn't in the plan at all).
  def before(history = PlanHistory.new(item.plan_changes.to_a))
    history.onward_at(only_month? ? month : month.prev_month)
  end

  def pointless?
    was = before(PlanHistory.new(item.plan_changes.reload.to_a))
    return off? if was.nil?

    was.off? == off? && (off? || item.class.full_plan(was.settings) == item.class.full_plan(settings))
  end

  # Months already over aren't changed by undoing what they were planned at.
  def undoable? = only_month? || month >= Date.current.beginning_of_month

  # Back to what it was. Undoing the month something was added takes its
  # later changes too: there'd be nothing for them to change.
  def undo!
    transaction do
      if !only_month? && before.nil?
        item.plan_changes.where(month: month..).destroy_all
      else
        destroy!
      end
      item.forget_if_unused
    end
  end
end
