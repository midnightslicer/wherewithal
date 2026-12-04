require "net/http"

# The assistant's provider: one POST to {base_url}/chat/completions, the
# OpenAI-compatible shape most providers accept. One call is one model
# turn; Assistant::Run does the looping.
#
# Messages are plain hashes in that shape ({role:, content:, tool_calls:},
# {role: "tool", tool_call_id:, content:}) so they can be stored and sent
# back as they were.
class Assistant::ChatCompletions
  MAX_TOKENS = 4096
  TIMEOUT = 120

  # `message` is the assistant message as returned; `finish_reason` is
  # "stop", "tool_calls", "length", "content_filter", ...
  Reply = Data.define(:message, :finish_reason) do
    def tool_calls = Array(message["tool_calls"])
    def text = message["content"].to_s.strip
  end

  # Tests can swap the transport: call(uri, request) -> [status, body].
  def self.default_transport
    ->(uri, request) {
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 10, read_timeout: TIMEOUT) do |http|
        response = http.request(request)
        [ response.code.to_i, response.body.to_s ]
      end
    }
  end
  class_attribute :transport, default: default_transport

  def initialize(base_url:, api_key:, model:)
    @uri = URI.join(base_url.to_s.chomp("/") + "/", "chat/completions")
    @api_key = api_key
    @model = model
  end

  def reply(system:, messages:, tools:)
    body = { model: @model, max_tokens: MAX_TOKENS, messages: [ { role: "system", content: system } ] + messages }
    body[:tools] = tools if tools.any?

    request = Net::HTTP::Post.new(@uri)
    request["Content-Type"] = "application/json"
    request["Authorization"] = "Bearer #{@api_key}" if @api_key.present?
    request["X-Title"] = AppSettings.app_name # OpenRouter shows this in its activity list
    request.body = body.to_json

    status, raw = transport.call(@uri, request)
    data = JSON.parse(raw) rescue {}
    raise Assistant::Error, failure(status, data) unless status == 200 && data["choices"].present?

    choice = data["choices"].first
    Reply.new(message: choice["message"].to_h.slice("role", "content", "tool_calls").merge("role" => "assistant").compact,
              finish_reason: choice["finish_reason"].to_s)
  rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError, URI::InvalidURIError => error
    Rails.logger.warn("Assistant request failed: #{error.class}: #{error.message}")
    raise Assistant::Error, "Couldn't reach the assistant at #{@uri.host || 'its address'}. Check the address in Admin, Assistant, and the server's connection."
  end

  private

  def failure(status, data)
    detail = data.dig("error", "message").to_s.truncate(160).presence
    Rails.logger.warn("Assistant request failed: #{status} #{detail}")
    case status
    when 401, 403 then "The assistant's key was turned down. An admin can check it under Admin, Assistant."
    when 404 then "The assistant's provider doesn't know that model or address#{": #{detail}" if detail}."
    when 429 then "The assistant is busy right now (too many requests). Try again in a minute."
    else "The assistant couldn't answer (#{status})#{": #{detail}" if detail}. Try again in a minute."
    end
  end
end
