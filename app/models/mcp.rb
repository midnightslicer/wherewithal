# Builds the MCP server for one request: the tools, the skill resource,
# and the bearer check (a `ww_…` key, as the REST API's). Built per request
# so dev reloading works and the allowed hosts come from the request.
module Mcp
  TOOLS = [
    Mcp::Tools::GetBudgetTool,
    Mcp::Tools::GetMonthTool,
    Mcp::Tools::ListUnsortedTool,
    Mcp::Tools::FileTransactionTool,
    Mcp::Tools::FileTransactionsTool,
    Mcp::Tools::AddCashTool,
    Mcp::Tools::SplitTransactionTool,
    Mcp::Tools::AddCategoryTool,
    Mcp::Tools::UpdateCategoryTool,
    Mcp::Tools::RemoveCategoryTool,
    Mcp::Tools::AddIncomeSourceTool,
    Mcp::Tools::UpdateIncomeSourceTool,
    Mcp::Tools::RemoveIncomeSourceTool,
    Mcp::Tools::SetMonthIncomeTool,
    Mcp::Tools::RefreshBanksTool
  ].freeze

  module_function

  def build(request)
    api_url = AgentSkill.api_url(request.base_url)
    skill = MCP::Resource.define(
      uri: "skill://wherewithal/SKILL.md",
      name: "wherewithal-skill",
      title: "Wherewithal skill",
      description: "The skill that teaches an agent the Wherewithal API (SKILL.md).",
      mime_type: "text/markdown"
    ) { MCP::Resource::TextContents.new(text: AgentSkill.files(api_url: api_url).fetch("SKILL.md"),
                                        uri: "skill://wherewithal/SKILL.md", mime_type: "text/markdown") }

    MCP::Server.new(
      name: "wherewithal",
      title: "Wherewithal",
      version: AgentSkill.version,
      instructions: "Wherewithal: a private budget. Call get_budget first for ids, then get_month " \
                    "or list_unsorted. Money is integer cents (amount_cents) or dollars (amount). " \
                    "This key reaches one budget only, as the person who made it; read-only keys can't change anything.",
      tools: TOOLS,
      resources: [ skill ]
    )
  end

  # The token check: a `ww_…` key, like ApiKey.authenticate. The key's id
  # rides in the claims, so tools look it up through Mcp::Context.
  class KeyVerifier
    def verify(token)
      key = ApiKey.authenticate(token)
      return nil unless key

      MCP::Server::OAuth::AccessToken.new(token: token, subject: key.user_id.to_s, scopes: [ "wherewithal" ],
                                          claims: { api_key_id: key.id })
    end
  end
end
