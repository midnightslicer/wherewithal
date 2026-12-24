# Bring your own agent: the Agents page (keys to the API, for the current
# budget) and the skill that teaches an agent the API, as a zip to
# download (AgentSkill). An agent given a key can also fetch the skill
# itself (Api::V1::SkillsController).
class AgentsController < ApplicationController
  include BudgetScoped

  def show
    @keys = current_budget.api_keys.includes(user: :avatar_attachment).newest_first.to_a
    @new_token = flash[:api_key_token]
    @new_key = @keys.find { _1.id == flash[:api_key_id] } if @new_token
    @key = current_budget.api_keys.new(can_change: true)
  end

  def skill
    send_data AgentSkill.zip(api_url: api_url), filename: "#{AgentSkill::NAME}-skill.zip", type: "application/zip"
  end

  private

  def api_url = AgentSkill.api_url(request.base_url)
  helper_method :api_url

  # What to paste to an agent: the key, where it works, and where the
  # skill is, so it sets itself up from this alone.
  def message_for_agent(token)
    <<~TEXT.strip
      Here's the key to my budget in #{app_name}. Can you help me manage it?

      Address: #{api_url}
      Key: #{token}

      Start with GET #{api_url}/skill, sending the key as "Authorization: Bearer <key>". It's a skill that explains how everything works: install it if you can, then follow it. Keep the key private.
    TEXT
  end
  helper_method :message_for_agent
end
