# A budget's assistant: an AI model that can read and change the budget
# for the people on it, through the same rules the pages use
# (Assistant::Toolbox).
#
# Each budget brings its own: its members pick any provider with an
# OpenAI-compatible Chat Completions API (OpenRouter, OpenAI, a local
# Ollama or LM Studio, ...), and set its address, their key and the model
# on the assistant page (stored on the budget, key encrypted). Nothing is
# sent anywhere until they do and turn it on, and it only ever sees that
# one budget. The model must support tool calling.
module Assistant
  class Error < StandardError; end

  DEFAULT_BASE_URL = "https://openrouter.ai/api/v1".freeze

  # Offered as suggestions on the settings form; any provider of this shape works.
  PRESETS = {
    "OpenRouter" => "https://openrouter.ai/api/v1",
    "OpenAI" => "https://api.openai.com/v1",
    "Ollama" => "http://localhost:11434/v1",
    "LM Studio" => "http://localhost:1234/v1"
  }.freeze

  module_function

  # Set up enough to call: a model (a local server may not need a key).
  def configured?(budget)
    budget.present? && budget.assistant_model.present?
  end

  # Set up and turned on: the menus show it and it may act.
  def available_for?(budget)
    configured?(budget) && budget.assistant_enabled?
  end

  # Tests swap this for a fake (test/support/fake_assistant_provider.rb).
  mattr_accessor :provider_class, default: nil

  def provider(budget)
    (provider_class || Assistant::ChatCompletions).new(base_url: budget.assistant_base_url.presence || DEFAULT_BASE_URL,
                                                       api_key: budget.assistant_api_key, model: budget.assistant_model)
  end
end
