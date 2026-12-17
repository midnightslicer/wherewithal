# Making and turning off keys for people's own agents (ApiKey), on the
# Agents page. A key is made for the current budget, as you; the key itself
# is handed to the page once through the flash, like an invitation link.
# Anyone on the budget can turn off any key to it (everyone on a budget can
# do everything), and the others hear when one is made.
class ApiKeysController < ApplicationController
  include BudgetScoped

  rate_limit to: 20, within: 1.hour, only: :create, with: -> {
    redirect_to agents_path, alert: "That's a lot of keys at once. Wait a while and try again."
  }

  def create
    key = current_budget.api_keys.new(user: current_user, **params.require(:api_key).permit(:name, :can_change))
    if key.save
      current_budget.notify_members(except: current_user, category: "budget_changes", path: "/agents", tag: "agents-#{current_budget.id}",
                                    title: "#{current_user.display_name} connected #{key.name} to #{current_budget.name}",
                                    body: "#{key.name} is #{current_user.display_name}'s agent. It can #{key.can_change? ? 'read and change' : 'read'} the budget.")
      flash[:api_key_token] = key.token
      flash[:api_key_id] = key.id
      redirect_to agents_path(anchor: "new-key"), notice: "Made a key for #{key.name}. Copy it now: it won't be shown again."
    else
      redirect_to agents_path, alert: "No key was made: #{key.errors.full_messages.to_sentence}."
    end
  end

  def destroy
    key = current_budget.api_keys.find_by(id: params[:id]) or return not_found
    key.destroy!
    if key.user != current_user && key.user.budgets.include?(current_budget)
      Notifier.notify(key.user, budget: current_budget, category: "budget_changes", path: "/agents", tag: "agents-#{current_budget.id}",
                      title: "#{current_user.display_name} turned off #{key.name}'s key to #{current_budget.name}",
                      body: "#{key.name} can't reach the budget any more. Make a new key on the Agents page if it should.")
    end
    redirect_to agents_path, notice: "Turned off #{key.name}'s key. It can't reach #{current_budget.name} any more.", status: :see_other
  end
end
