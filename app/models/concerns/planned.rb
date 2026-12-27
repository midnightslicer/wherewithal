# Something in the plan (a Category, an IncomeSource). Its row is only its
# name and place in the list; what it's planned at is `plans` settings, kept
# as dated changes (PlanChange) and read for one month at a time:
#
#   category.plan_month = Date.new(2027, 4)   # this month unless it's set
#   category.amount                           # April's
#   category.applies = "only"                 # or "on": from April on
#   category.update!(amount: "900")
#
# They're ordinary attributes otherwise: forms, validations and `changed?`
# work as if they were columns. They're read when first asked for, so a list
# that only wants names (a transaction's category) costs nothing; for a
# month's worth, PlanTimeline reads everything at once.
module Planned
  extend ActiveSupport::Concern

  APPLIES = %w[on only].freeze

  included do
    include RefreshesBudget

    class_attribute :plan_settings, default: []
    has_many :plan_changes, as: :item, dependent: :delete_all, inverse_of: :item
    attr_reader :plan_change

    before_validation :read_plan
    after_save :write_plan
  end

  class_methods do
    # Settings as they're kept, with the defaults for any it was saved without.
    def full_plan(settings) = (@plan_defaults ||= new.attributes.slice(*plan_settings).as_json).merge(settings || {})

    def plans(name, type, default: nil)
      attribute name, type, default: default
      self.plan_settings += [ name.to_s ]
      define_method(name) { read_plan; super() }
      define_method(:"#{name}=") { |value| read_plan; super(value) }
      define_method(:"#{name}_was") { read_plan; super() }
    end
  end

  def plan_month = @plan_month || Date.current.beginning_of_month

  # Another month: its settings are read when next asked for.
  def plan_month=(month)
    @plan_month = month.to_date.beginning_of_month
    @plan_read = false
  end

  # How far a change reaches: "on" (from the month on) or "only". Unless
  # it's said, what a month has of its own stays its own.
  def applies = @applies || (own_plan? ? "only" : "on")

  def applies=(value)
    @applies = value.presence_in(APPLIES)
  end

  # In the month's plan.
  def on_plan?
    return true if new_record?

    read_plan
    @plan_change.present? && !@plan_change.off?
  end

  # The month has its own settings for it, apart from the plan's.
  def own_plan?
    read_plan
    !!@plan_change&.only_month?
  end

  def plan_history = PlanHistory.new(plan_changes.reload.to_a)

  def reload(...)
    super.tap { @plan_read = @starting_over = false }
  end

  # Takes on what a month has it at (PlanTimeline, read_plan). Outside the
  # plan it shows how it was, so there's something to go by.
  def settle_on(history, month)
    @plan_read = true
    @plan_month = month
    @plan_change = history.at(month)
    settings = self.class.full_plan((@plan_change || history.first)&.settings)
    plan_settings.each { |name| public_send(:"#{name}=", settings[name]) }
    clear_attribute_changes(plan_settings)
  end

  # Added again after being out of the plan: the same one, with nothing of
  # how it used to be planned.
  def start_over(month)
    self.plan_month = month
    @plan_read = @starting_over = true
    @plan_change = nil
    self
  end

  # Out of the plan, from its month on or for that month alone. Months
  # before keep it, and what's filed under it stays there. Changes that were
  # waiting for later go with it.
  def take_off!
    self.applies = applies # as it is now, for saying so afterwards
    only = applies == "only"
    settings = attributes.slice(*plan_settings).as_json if on_plan?
    transaction do
      plan_changes.where(month: plan_month..).destroy_all unless only
      PlanChange.put(self, month: plan_month, only: only, off: true, settings: settings || plan_change&.settings || {})
      forget_if_unused
    end
    @plan_read = false
  end

  # Never planned and never used: it may as well not have been.
  def forget_if_unused
    destroy! if plan_changes.reload.none? && !used?
  end

  private

  def starting_over? = !!@starting_over

  def read_plan
    settle_on(plan_history, plan_month) unless @plan_read || new_record? || destroyed?
  end

  def write_plan
    @plan_read = true if previously_new_record? # what was typed is its plan
    changed = previously_new_record? || starting_over? || !on_plan? || saved_changes.keys.intersect?(plan_settings)
    return unless changed || (own_plan? && applies == "on")

    # As they'll be read back, so two alike compare as alike.
    settings = attributes.slice(*plan_settings).as_json
    PlanChange.put(self, month: plan_month, only: applies == "only", settings: settings)
    @plan_read = true
    @starting_over = false
    @plan_change = plan_history.at(plan_month)
  end
end
