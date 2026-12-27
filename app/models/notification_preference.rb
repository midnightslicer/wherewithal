# One person's choice for one kind of update: push and/or email. Rows only
# exist once someone saves the Notifications page; until then (and for any
# category added later) the defaults in CATEGORIES apply.
class NotificationPreference < ApplicationRecord
  Category = Data.define(:key, :label, :hint, :push, :email)

  # Display order on the Notifications page. Email defaults are off except
  # for a bank connection that stopped working, which needs someone to act.
  CATEGORIES = [
    Category.new("new_transactions", "New transactions to sort", "Money came in or went out and is waiting in the tray", true, false),
    Category.new("over_plan", "Over the plan", "A category goes over what you planned for the month", true, false),
    Category.new("bank_problems", "Bank connection problems", "A bank stopped answering, or needs connecting or signing in to again", true, true),
    Category.new("budget_changes", "Changes by others", "Someone else on your budget, or their agent, changed the plan", false, false)
  ].index_by(&:key).freeze

  belongs_to :user

  validates :category, inclusion: { in: CATEGORIES.keys }, uniqueness: { scope: :user_id }
  validates :push, :email, inclusion: { in: [ true, false ] }

  after_initialize :apply_defaults, if: :new_record?

  def self.category(key)
    CATEGORIES.fetch(key.to_s) { raise ArgumentError, "unknown notification category #{key.inspect}" }
  end

  # Every category in display order, saved or default, for the form.
  def self.matrix_for(user)
    CATEGORIES.each_key.map { |key| user.notification_preference(key) }
  end

  def definition
    self.class.category(category)
  end

  delegate :label, :hint, to: :definition

  private

  def apply_defaults
    return unless CATEGORIES.key?(category)

    self.push = definition.push if push.nil?
    self.email = definition.email if email.nil?
  end
end
