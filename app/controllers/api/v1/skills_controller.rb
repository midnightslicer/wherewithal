# GET /api/v1/skill: the skill itself (AgentSkill), for any key, read-only
# ones too. How an agent given only a key and this address sets itself up,
# and how an installed skill replaces itself with a newer version.
module Api
  module V1
    class SkillsController < BaseController
      def show
        render json: {
          name: AgentSkill::NAME,
          version: AgentSkill.version,
          instructions: "This is the skill for using this budget's API. If you can install skills, save each of `files` " \
                        "at its path in a skill folder named #{AgentSkill::NAME} (replacing any older copy completely), " \
                        "then read SKILL.md and follow it. If you can't, read SKILL.md and reference/api.md here and " \
                        "follow them for this conversation. Never put the key in these files.",
          files: AgentSkill.files(api_url: AgentSkill.api_url(request.base_url))
        }
      end
    end
  end
end
