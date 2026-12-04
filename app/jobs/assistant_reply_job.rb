# Answers someone's message to the assistant (it can take a while: the
# model may use several tools), then refreshes their assistant page.
class AssistantReplyJob < ApplicationJob
  queue_as :default

  def perform(budget_id, user_id)
    budget = Budget.find_by(id: budget_id)
    user = budget&.users&.find_by(id: user_id)
    return unless user && Assistant.available_for?(budget)

    Assistant::Chat.new(budget, user).answer!
  ensure
    Turbo::StreamsChannel.broadcast_refresh_to(user, :assistant) if user
  end
end
