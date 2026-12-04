# A stand-in for an OpenAI-compatible provider (Assistant::ChatCompletions
# .transport): answers each request with the next canned reply and keeps
# the requests (URI, headers, parsed body).
class FakeChatCompletions
  attr_reader :requests

  def initialize(*replies)
    @replies = replies
    @requests = []
  end

  def self.text(content) = { "role" => "assistant", "content" => content }

  def self.tool_call(id, name, arguments)
    { "role" => "assistant", "content" => nil,
      "tool_calls" => [ { "id" => id, "type" => "function", "function" => { "name" => name, "arguments" => arguments.to_json } } ] }
  end

  def call(uri, request)
    @requests << { uri: uri, authorization: request["Authorization"], body: JSON.parse(request.body) }
    reply = @replies.shift or return [ 500, { error: { message: "no more replies" } }.to_json ]
    return reply if reply.is_a?(Array) # [status, body]

    finish = reply["tool_calls"] ? "tool_calls" : "stop"
    [ 200, { choices: [ { message: reply, finish_reason: finish } ] }.to_json ]
  end

  def install
    Assistant::ChatCompletions.transport = self
    yield self
  ensure
    Assistant::ChatCompletions.transport = Assistant::ChatCompletions.default_transport
  end
end
