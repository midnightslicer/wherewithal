class User < ApplicationRecord
  # Devise, passkeys, two-step verification and sign-in links. No
  # :registerable: accounts come only from setup and invitations.
  include HearthAuth::Authenticatable

  PALETTE = %w[
    #6366f1 #8b5cf6 #ec4899 #f43f5e #ef4444 #f97316 #f59e0b #eab308
    #84cc16 #22c55e #10b981 #14b8a6 #06b6d4 #0ea5e9 #3b82f6 #64748b
    #a8a29e #d97706 #9333ea #0f766e
  ].freeze

  include SmallPhoto

  small_photo :avatar

  # A new name, colour or photo shows on every page of their budgets.
  after_update_commit -> { budgets.each(&:broadcast_refresh) },
                      if: -> { saved_change_to_first_name? || saved_change_to_last_name? || saved_change_to_color? || attachment_changes.key?("avatar") }

  validates :first_name, presence: true, length: { maximum: 60 }
  validates :last_name, length: { maximum: 60 }
  normalizes :first_name, with: ->(name) { name.squish }
  normalizes :last_name, with: ->(name) { name.squish.presence }

  scope :by_name, -> { order(:first_name, :last_name) }

  # Who may start budgets, so they can't multiply without the admin: admins
  # as many as they like; someone an admin invited, up to BUDGET_ALLOWANCE
  # (the one they set up with included); people they invite, none. Leaving
  # a budget doesn't give a start back (started_budgets keeps counting it).
  BUDGET_ALLOWANCE = 5

  def may_start_budgets? = admin? || budget_allowance.positive?
  def can_start_budgets? = admin? || started_budgets.count < budget_allowance

  # Joining through an invitation an admin sent.
  def invited_by_admin!
    update!(budget_allowance: BUDGET_ALLOWANCE) if budget_allowance < BUDGET_ALLOWANCE
  end

  # What most places show: just the first name ("Sam filed Kroger").
  def display_name = first_name

  # Where people need telling apart (the people on a budget, admin pages,
  # invitations): "Sam Rivera", or just "Sam" without a last name.
  def full_name = [ first_name, last_name ].compact_blank.join(" ")
  validates :color, format: { with: /\A#[0-9a-fA-F]{6}\z/, message: "must be a 6-digit hex color" }

  # Notification settings (the Notifications page).
  QUIET_STEP = 30 # quiet hours start and end on the hour or half hour
  validates :quiet_hours_start, :quiet_hours_end,
            inclusion: { in: (0...24 * 60).step(QUIET_STEP).to_a, message: "isn't a time" }, allow_nil: true
  validate :quiet_hours_complete

  has_many :budget_memberships, dependent: :destroy
  has_many :budgets, through: :budget_memberships
  has_many :started_budgets, class_name: "Budget", foreign_key: :started_by_id, inverse_of: :started_by, dependent: :nullify
  has_many :push_subscriptions, dependent: :delete_all
  has_many :notification_preferences, dependent: :delete_all
  has_many :invitations_sent, class_name: "Invitation", foreign_key: :invited_by_id, dependent: :nullify
  has_many :assistant_messages, dependent: :delete_all

  # The colour picker's "Custom color" box. It has its own name so it can't
  # override the palette swatch (both used to post user[color], and the box,
  # prefilled with the old colour, came last and won). Filled in, it wins.
  attr_accessor :custom_color

  before_validation :apply_custom_color
  # New accounts aren't told what changed before they joined (AppVersion).
  before_create { self.last_seen_version ||= AppVersion::CURRENT }
  before_validation :normalize_color

  # A colour from the palette nobody in the budget is using yet, so new
  # people get a distinct card without having to pick one.
  def self.suggested_color(budget = nil)
    taken = budget ? budget.users.pluck(:color) : []
    (PALETTE - taken).sample || PALETTE.sample
  end

  # ---- Notifications ----

  # This person's choice for a kind of update, saved or the default.
  def notification_preference(category)
    category = NotificationPreference.category(category).key
    notification_preferences.find { |preference| preference.category == category } ||
      NotificationPreference.new(user: self, category: category)
  end

  def notifications_paused?(now = Time.current)
    notifications_paused_until.present? && notifications_paused_until > now
  end

  def quiet_hours?
    quiet_hours_start.present? && quiet_hours_end.present? && quiet_hours_start != quiet_hours_end
  end

  # Whether `time` falls in quiet hours, read on `time`'s own clock (pass it
  # in the budget's zone). 22:00-07:00 runs across midnight.
  def quiet_at?(time)
    return false unless quiet_hours?

    minute = time.hour * 60 + time.min
    if quiet_hours_start < quiet_hours_end
      minute >= quiet_hours_start && minute < quiet_hours_end
    else
      minute >= quiet_hours_start || minute < quiet_hours_end
    end
  end

  # In memory when the budgets are already loaded, else one query.
  def member_of?(budget)
    budgets.include?(budget)
  end

  # Changes the sign-in email. With a password, it's asked for first (the
  # email is half of signing in); a passkey-only account is already proven
  # by its session. The old address hears about it, if email is set up.
  def change_email(new_email, current_password: nil)
    old_email = email
    self.email = new_email
    if password_set? && !valid_password?(current_password.to_s)
      errors.add(:current_password, current_password.blank? ? "can't be blank" : "is incorrect")
      self.email = old_email
      return false
    end
    return false unless save

    send_devise_notification(:email_changed, to: old_email) if saved_change_to_email? && AppSettings.smtp_configured?
    true
  end

  private

  def apply_custom_color
    self.color = custom_color if custom_color.present?
  end

  def quiet_hours_complete
    return if quiet_hours_start.nil? == quiet_hours_end.nil?

    errors.add(:base, "Quiet hours need both a start and an end.")
  end

  def normalize_color
    self.color = color.to_s.strip.downcase.presence || PALETTE.first
    self.color = "##{color}" unless color.start_with?("#")
  end
end
