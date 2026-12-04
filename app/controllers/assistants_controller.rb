# The budget's assistant: its settings (which AI, whose key: everyone on
# the budget brings their own, see Assistant), your own conversation with
# it, and asking it to sort the tray. Anyone on the budget can set it up
# or turn it off; the others hear about it.
class AssistantsController < ApplicationController
  include BudgetScoped

  before_action :require_assistant!, only: [ :message, :sort ]

  rate_limit to: 30, within: 10.minutes, only: [ :message, :sort, :test ], with: -> {
    redirect_to assistant_path, alert: "That's a lot of requests at once. Give it a few minutes."
  }

  def show
    @budget = current_budget
    @chat = Assistant::Chat.new(current_budget, current_user)
    @messages = @chat.messages.to_a
  end

  # The settings. The key is never sent back to the browser: a blank field
  # keeps it, and the checkbox removes it.
  def update
    @budget = current_budget
    attrs = params.require(:budget).permit(:assistant_base_url, :assistant_model, :assistant_api_key, :clear_key,
                                           :assistant_enabled, :assistant_sorts_new)
    key = attrs.delete(:assistant_api_key)
    attrs[:assistant_api_key] = nil if attrs.delete(:clear_key) == "1"
    attrs[:assistant_api_key] = key.strip if key.present?
    @budget.assign_attributes(attrs)
    @budget.assistant_enabled = false unless Assistant.configured?(@budget)
    switched = @budget.assistant_enabled_changed?

    if @budget.save
      if switched
        @budget.notify_members(except: current_user, category: "budget_changes", path: "/assistant", tag: "assistant-#{@budget.id}",
                               title: "#{current_user.display_name} #{@budget.assistant_enabled? ? 'turned on the assistant for' : 'turned off the assistant for'} #{@budget.name}")
      end
      redirect_to assistant_path, notice: @budget.assistant_enabled? ? "Saved. The assistant is on for #{@budget.name}." : "Saved. The assistant is off for #{@budget.name}."
    else
      @chat = Assistant::Chat.new(current_budget, current_user)
      @messages = @chat.messages.to_a
      render :show, status: :unprocessable_content
    end
  end

  # One short request with nothing from the budget in it, so a wrong
  # address, key or model shows up here.
  def test
    return redirect_to(assistant_path, alert: "Fill in a model first.") unless Assistant.configured?(current_budget)

    reply = Assistant.provider(current_budget).reply(system: "Reply with one short friendly sentence.",
                                                     messages: [ { "role" => "user", "content" => "Say hello." } ], tools: [])
    redirect_to assistant_path, notice: "It works. It said: “#{reply.text.truncate(200)}”"
  rescue Assistant::Error => error
    redirect_to assistant_path, alert: error.message
  end

  def message
    chat = Assistant::Chat.new(current_budget, current_user)
    text = params[:text].to_s.strip.first(4000)
    if text.blank?
      redirect_to assistant_path, alert: "Type something to ask first."
    elsif chat.waiting?
      redirect_to assistant_path, alert: "Still working on your last message. The page updates when it answers."
    elsif chat.full?
      redirect_to assistant_path, alert: "This conversation is as long as it can get. Start a new one to carry on."
    else
      chat.ask!(text)
      AssistantReplyJob.perform_later(current_budget.id, current_user.id)
      redirect_to assistant_path(anchor: "latest")
    end
  end

  # Sort the tray now, from the Month page.
  def sort
    if current_budget.categories.none?
      redirect_to plan_path, alert: "Add some categories first, so the assistant has somewhere to file things."
    else
      AssistantSortJob.perform_later(current_budget.id, current_user.id)
      redirect_back_or_to root_path, notice: "The assistant is sorting the tray. It files what it's sure of and leaves the rest for you."
    end
  end

  def destroy
    Assistant::Chat.new(current_budget, current_user).clear!
    redirect_to assistant_path, notice: "Started a new conversation.", status: :see_other
  end

  private

  def require_assistant!
    return if Assistant.available_for?(current_budget)

    redirect_to assistant_path(anchor: "settings"), alert: "The assistant is off for #{current_budget.name}. Set it up below first."
  end
end
