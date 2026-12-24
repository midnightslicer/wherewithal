# A key for someone's own AI agent (or script) to use the API (Api::V1).
# It reaches one budget, as the person who made it: what the agent changes
# is done in their name, and the key stops working if they leave the
# budget (or the budget, or their account, goes).
#
# Its name is the agent's own ("Hermes"): everything it does says so
# ("Filed under Groceries by Hermes", "Hermes added Haircuts to the plan"),
# so it's unique on the budget.
#
# The key itself ("ww_" and 40 letters and digits) is shown once, when
# it's made; only its SHA-256 digest is kept, like an invitation's token.
# A key that `can_change` may do anything a person on the budget can do
# from the pages, except connect banks or change who's on it; without it,
# it only reads.
class ApiKey < ApplicationRecord
  PREFIX = "ww_".freeze
  # Plenty for one person's agents, few enough that the Agents page stays short.
  MAX_PER_PERSON = 10

  belongs_to :budget
  belongs_to :user

  validates :name, presence: true, length: { maximum: 40 }
  validate :name_unused, if: -> { name.present? && budget }
  validates :token_digest, presence: true, uniqueness: true
  validate :room_for_another, on: :create

  normalizes :name, with: ->(name) { name.squish }

  # Only known right after `create`: shown once, never stored.
  attr_reader :token

  before_validation :generate_token, on: :create

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }

  # The key for the Authorization header's token, if it's still good: its
  # person is still on its budget. Compared by digest, so lookup time says
  # nothing about how close a guess was.
  def self.authenticate(token)
    token = token.to_s
    return nil unless token.start_with?(PREFIX) && token.length.between?(20, 100)

    on_the_budget = "INNER JOIN budget_memberships ON budget_memberships.budget_id = api_keys.budget_id " \
                    "AND budget_memberships.user_id = api_keys.user_id"
    joins(on_the_budget).eager_load(:budget, :user).find_by(token_digest: digest(token))
  end

  def self.digest(token) = OpenSSL::Digest::SHA256.hexdigest(token)

  # Last used, at most once a minute, so a busy agent isn't a write a request.
  def touch_used!
    update_column(:last_used_at, Time.current) if last_used_at.nil? || last_used_at < 1.minute.ago
  end

  # "ww_…k2Qd", to tell keys apart on the page.
  def hint = "#{PREFIX}…#{last_four}"

  private

  def generate_token
    @token = PREFIX + SecureRandom.alphanumeric(40)
    self.token_digest = self.class.digest(@token)
    self.last_four = @token.last(4)
  end

  def name_unused
    return unless budget.api_keys.where("LOWER(name) = ?", name.downcase).where.not(id: id).exists?

    errors.add(:name, "is already an agent on #{budget.name}. Each needs its own name, since it's shown on everything it does")
  end

  def room_for_another
    return unless budget && user
    return if budget.api_keys.where(user: user).count < MAX_PER_PERSON

    errors.add(:base, "You already have #{MAX_PER_PERSON} keys on #{budget.name}. Turn one off to make room")
  end
end
