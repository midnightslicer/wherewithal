# One message in someone's conversation with a budget's assistant, stored
# exactly as it went to or came from the model (content is the whole
# message in the OpenAI-compatible shape), so the conversation can be
# sent back as it was. Roles: "user" (what they typed), "assistant" (its
# replies and tool calls) and "tool" (what a tool did).
class AssistantMessage < ApplicationRecord
  belongs_to :budget
  belongs_to :user

  validates :role, inclusion: { in: %w[user assistant tool] }

  scope :in_order, -> { order(:id) }

  # Only the fields the API knows (a failed reply carries "failed").
  def to_api = content.to_h.slice("role", "content", "tool_calls", "tool_call_id")

  def failed? = content["failed"].present?

  # What someone typed.
  def typed_text
    content["content"].to_s.presence if role == "user"
  end

  # What the assistant said.
  def reply_text
    content["content"].to_s.strip.presence if role == "assistant"
  end

  # The sentence a tool left ("Filed Kroger under Groceries").
  def done_note
    JSON.parse(content["content"].to_s)["done"] if role == "tool"
  rescue JSON::ParserError
    nil
  end
end
