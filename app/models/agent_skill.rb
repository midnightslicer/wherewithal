# The skill that teaches an agent the API: SKILL.md and its reference,
# written for this server (its API address is in them) and holding no key.
# Downloaded as a zip from the Agents page, or fetched by an agent with its
# key (GET /api/v1/skill), which is how an agent given only a key sets
# itself up, and how an installed skill updates itself.
#
# `version` is a digest of the templates, so any change to them is a new
# version without anyone remembering to bump it. Every API answer carries
# it (X-Skill-Version, and GET /api/v1's `skill`); the skill tells the
# agent to compare it with its own copy's and fetch the new one.
module AgentSkill
  NAME = "wherewithal".freeze
  # What's in the skill: path => template (app/views/agents/skill/*.text.erb).
  FILES = { "SKILL.md" => "agents/skill/skill", "reference/api.md" => "agents/skill/api" }.freeze

  module_function

  def version
    return compute_version if Rails.env.development? # templates change under a running server

    @version ||= compute_version
  end

  # The API's address on this server: the app_url setting (what links in
  # emails use), else the address the request came in on.
  def api_url(request_base_url)
    base = AppSettings.url_options.any? ? AppSettings.app_url : request_base_url
    "#{base.chomp('/')}/api/v1"
  end

  # { "SKILL.md" => "…", "reference/api.md" => "…" }
  def files(api_url:)
    FILES.transform_values do |template|
      ApplicationController.render(template: template, formats: [ :text ], layout: false,
                                   locals: { api_url: api_url, skill_version: version })
    end
  end

  # The files under NAME/, as a zip, for uploading to an agent.
  def zip(api_url:)
    Zip::OutputStream.write_buffer do |out|
      files(api_url: api_url).each do |path, content|
        out.put_next_entry("#{NAME}/#{path}")
        out.write(content)
      end
    end.string
  end

  def compute_version
    sources = FILES.values.map { |template| Rails.root.join("app/views/#{template}.text.erb").read }
    Digest::SHA256.hexdigest(sources.join("\0")).first(12)
  end
end
