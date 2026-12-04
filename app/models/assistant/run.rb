# The tool-calling loop: ask the model, do the tools it calls, hand back
# the results, until it's finished (or has gone round MAX_TURNS times).
# Every message is passed to `record` as it's made, so a conversation can
# be stored as it goes and replayed exactly (Assistant::Chat).
class Assistant::Run
  MAX_TURNS = 12

  attr_reader :replies

  def initialize(toolbox:, system:, messages:, record: ->(_message) { })
    @toolbox = toolbox
    @system = system
    @messages = messages.dup
    @record = record
    @replies = []
  end

  # Returns the final reply's text.
  def call
    provider = Assistant.provider(@toolbox.budget)
    MAX_TURNS.times do
      reply = provider.reply(system: @system, messages: @messages, tools: @toolbox.definitions)
      @replies << reply
      add(reply.message)

      if reply.tool_calls.any?
        reply.tool_calls.each { |call| add(result_for(call)) }
      elsif reply.finish_reason == "length"
        return [ reply.text, "(That answer ran long and was cut off.)" ].compact_blank.join("\n\n")
      else
        return reply.text
      end
    end
    "That took more steps than I'm allowed in one go. Ask again to carry on."
  end

  private

  def add(message)
    @messages << message
    @record.call(message)
  end

  def result_for(call)
    function = call["function"].to_h
    input = function["arguments"].present? ? JSON.parse(function["arguments"]) : {}
    output = @toolbox.call(function["name"], input)
    { "role" => "tool", "tool_call_id" => call["id"], "content" => output.to_json }
  rescue JSON::ParserError
    { "role" => "tool", "tool_call_id" => call["id"], "content" => { error: "Those arguments weren't valid JSON." }.to_json }
  rescue Assistant::Toolbox::Refused => error
    { "role" => "tool", "tool_call_id" => call["id"], "content" => { error: error.message }.to_json }
  end
end
