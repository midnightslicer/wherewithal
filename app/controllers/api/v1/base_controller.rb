# The API people's own agents use (the skill from the Agents page teaches
# them it). A key (ApiKey) in `Authorization: Bearer ww_…` reaches one
# budget, as the person who made it; everything is looked up through that
# budget, so another budget's things are 404s, as on the pages (the one
# rule, AGENTS.md). JSON in and out; money is integer cents.
#
# The same models and validations as the pages do the work, so the API
# can't make anything the pages couldn't. It doesn't reach banks' tokens,
# who's on the budget, invitations or anyone's account.
module Api
  module V1
    class BaseController < ActionController::API
      # A request that can't be done: said back as {"error": "…"}.
      class Refused < StandardError
        attr_reader :status

        def initialize(message, status: :unprocessable_content)
          super(message)
          @status = status
        end
      end

      before_action :authenticate!
      # Which skill goes with this API, on every answer: an agent whose copy
      # says otherwise fetches GET /api/v1/skill (AgentSkill).
      before_action { response.headers["X-Skill-Version"] = AgentSkill.version }
      around_action :use_budget_time_zone
      # Generous for an agent sorting a tray one transaction at a time.
      rate_limit to: 600, within: 10.minutes, by: -> { @api_key&.id || request.remote_ip },
                 with: -> { render_error("That's a lot of requests at once. Wait a few minutes and try again.", :too_many_requests) }

      rescue_from Refused do |error|
        render_error(error.message, error.status)
      end
      rescue_from ActiveRecord::RecordInvalid do |error|
        render json: { error: "Nothing was saved: #{error.record.errors.full_messages.to_sentence}.",
                       errors: error.record.errors.full_messages }, status: :unprocessable_content
      end
      rescue_from ActionController::ParameterMissing do |error|
        render_error("Missing #{error.param}.", :unprocessable_content)
      end
      rescue_from ActionDispatch::Http::Parameters::ParseError do
        render_error("The request body isn't JSON we can read.", :bad_request)
      end

      private

      attr_reader :api_key

      def current_budget = api_key.budget
      def current_user = api_key.user
      # What the budget calls what this key does: "Filed under Groceries by Hermes".
      def agent_name = api_key.name

      def authenticate!
        token = request.authorization.to_s[/\ABearer\s+(\S+)\z/i, 1]
        @api_key = ApiKey.authenticate(token)
        unless @api_key
          response.headers["WWW-Authenticate"] = 'Bearer realm="Wherewithal"'
          message = token ? "That key doesn't work: it was turned off, or its person left the budget. Make a new one on the Agents page." :
                            "Send a key from the Agents page as Authorization: Bearer ww_…"
          return render_error(message, :unauthorized)
        end

        api_key.touch_used!
        Current.user = current_user
        Current.budget = current_budget
      end

      # On the budget's clock, so "this month" is everyone's month.
      def use_budget_time_zone(&)
        Time.use_zone(@api_key&.budget&.zone || Time.zone_default, &)
      end

      def require_change!
        return if api_key.can_change?

        raise Refused.new("This key can only read. Make one that can change the budget on the Agents page.", status: :forbidden)
      end

      def render_error(message, status)
        render json: { error: message }, status: status
      end

      # What happened, by name, plus whatever the agent needs next.
      def render_done(message, status: :ok, **body)
        render json: { message: message, **body }, status: status
      end

      # ----- Reading what was sent -----

      def find!(scope, id, what)
        found = scope.loaded? ? scope.find { _1.id == id.to_s.to_i } : scope.find_by(id: id)
        found or raise Refused.new("No #{what} #{id} in this budget.", status: :not_found)
      end

      # Money as `name` ("$1,250.50", "1250.5" or a number of dollars) or
      # `name_cents` (an integer): a string for the models' setters, which
      # refuse what they can't read. Nil when neither was sent.
      def money_param(name)
        if params.key?("#{name}_cents")
          cents = params["#{name}_cents"]
          raise Refused, "#{name}_cents must be a whole number of cents, like 125050." unless cents.to_s.match?(/\A\d+\z/)

          Money.format_plain(cents.to_i)
        elsif params.key?(name)
          params[name].to_s
        end
      end

      def boolean_param(name)
        ActiveModel::Type::Boolean.new.cast(params[name]) || false
      end

      # "2026-11" or "current" (also when left out).
      def month_param(value = params[:month])
        return Date.current.beginning_of_month if value.blank? || value.to_s == "current"

        month = Date.strptime(value.to_s, "%Y-%m")
        raise Refused, "#{value} is too far from today." unless (Date.current << 120..Date.current >> 24).cover?(month)

        month
      rescue Date::Error
        raise Refused, "#{value} isn't a month like 2026-11."
      end

      def date_param(name)
        value = params[name]
        return nil if value.blank?

        Date.iso8601(value.to_s)
      rescue Date::Error
        raise Refused, "#{name} isn't a date like 2026-11-24."
      end

      # Where to file something, from file_as (+ category_id, or income_from: an
      # income source's id or "other"): [as, category, income_from].
      # Callers deal with "unsorted" first.
      def filing_target(file_as = params[:file_as], category_id = params[:category_id], income_from = params[:income_from])
        file_as = file_as.to_s
        unless BankTransaction::FILED_AS.include?(file_as)
          raise Refused, "file_as must be category (with category_id), income or transfer, or unsorted to put it back in the tray."
        end

        category = find!(current_budget.categories, category_id, "category") if file_as == "category"
        if file_as == "income" && income_from.present?
          income_from = income_from.to_s == "other" ? :other : find!(current_budget.income_sources, income_from, "income source")
        else
          income_from = nil
        end
        [ file_as, category, income_from ]
      end

      # Tells the others on the budget, as the Plan page does ("Hermes added
      # Haircuts to the plan"). Not the key's person: their agent did it for them.
      def tell_others(what, path: "/plan", tag: "plan-#{current_budget.id}")
        current_budget.notify_members(except: current_user, category: "budget_changes", path: path, tag: tag,
                                      title: "#{agent_name} #{what}")
      end

      # Where a change to the plan starts (`month`, this month unless it's
      # sent) and how far it reaches (`applies`: "on" or "only"), as on the
      # pages: a month to come changes alone unless they say, and one that's
      # over always does.
      def set_plan_month(item)
        month = month_param(params[:month])
        raise Refused, "#{params[:month]} is too far from today: two years either way." unless (Date.current << 24..Date.current >> 24).cover?(month)
        if params.key?(:applies) && Planned::APPLIES.exclude?(params[:applies])
          raise Refused, "applies must be on (from that month on) or only (that month alone)."
        end
        raise Refused, "#{month.strftime('%B %Y')} is over, so only that month can change. Send applies: only." if month < Date.current.beginning_of_month && params[:applies] == "on"

        item.plan_month = month
        item.applies = params[:applies] || ("only" unless month == Date.current.beginning_of_month)
        item
      end

      def applies_text(item)
        if item.applies == "only" then ", just for #{item.plan_month.strftime('%B %Y')}"
        elsif item.plan_month > Date.current then ", from #{item.plan_month.strftime('%B %Y')} on"
        end
      end

      # ----- What's sent back -----

      def money(cents) = Money.format(cents)

      # "$40 a month", "10% of income", "$900 every 6 months".
      def plan_text(category)
        text =
          if category.percent? then "#{category.percent.to_s.delete_suffix('.0')}% of income#{', rounded up to $5' if category.round_up?}"
          elsif category.bill? then "#{money(category.amount_cents)} #{category.every_label.downcase}"
          else "#{money(category.amount_cents)} a month"
          end
        category.carry_over? && !category.bill? ? "#{text}, what's left carries over" : text
      end

      def transaction_json(transaction)
        {
          id: transaction.id,
          date: transaction.occurred_on.iso8601,
          payee: transaction.payee,
          description: transaction.bank_description.presence,
          note: transaction.note.presence,
          amount_cents: transaction.amount_cents,
          amount: money(transaction.amount_cents),
          status: transaction.status,
          pending: transaction.pending?,
          counts: !transaction.void? && transaction.bank_account.included?,
          account_id: transaction.bank_account_id,
          account: transaction.bank_account.label,
          cash: transaction.cash?,
          mercury_category: transaction.mercury_category.presence,
          filed_as: transaction.filed_as,
          category_id: transaction.single_category&.id,
          income_from: (transaction.other_income? ? "other" : transaction.income_source_id),
          slices: transaction.slices.sort_by { [ _1.position, _1.id ] }.map { slice_json(_1) },
          split: transaction.split?,
          refund_of_id: transaction.refund_of_id,
          mixed_payee: transaction.mixed_payee,
          filed_under: transaction.filing_label,
          filed_via: transaction.filed_via,
          filed_by: transaction.filed_by_name,
          entered_by: (transaction.entered_by_name if transaction.cash?)
        }
      end

      def slice_json(slice)
        {
          id: slice.id,
          category_id: slice.category_id,
          category: slice.category&.name,
          amount_cents: slice.amount_cents,
          amount: money(slice.amount_cents),
          note: slice.note.presence,
          items: Array(slice.items).map do |item|
            item = item.stringify_keys
            {
              name: item["name"],
              amount_cents: item["amount_cents"],
              amount: (money(item["amount_cents"]) unless item["amount_cents"].nil?)
            }.compact
          end
        }
      end

      def category_json(category)
        {
          id: category.id,
          name: category.name,
          must_pay: category.essential?,
          plan_type: category.plan_type,
          plan: plan_text(category),
          amount_cents: (category.amount_cents unless category.percent?),
          percent: (category.percent if category.percent?),
          round_up: (category.round_up? if category.percent?),
          every_months: category.every_months,
          due_month: category.due_month,
          carry_over: category.carries?,
          position: category.position
        }.compact
      end

      # `received` and `sources`: read once for a list of them.
      def income_source_json(source, received: nil, sources: nil)
        {
          id: source.id,
          name: source.name,
          amount_cents: source.amount_cents,
          frequency: source.frequency,
          frequency_label: source.frequency_label,
          plans_on: (source.plans_on if source.varies?),
          monthly_cents: source.monthly_cents,
          this_month_cents: source.brings_cents_in(Date.current.beginning_of_month, received: received || received_lately, sources: sources)
        }.compact
      end

      def income_sources_json(timeline = current_budget.timeline)
        received = received_lately
        sources = timeline.income_sources(Date.current.beginning_of_month)
        sources.map { income_source_json(_1, received: received, sources: sources) }
      end

      # This month and the one before.
      def received_lately = IncomeReceived.new(current_budget, [ Date.current.prev_month, Date.current ])

      def account_json(account)
        {
          id: account.id,
          name: account.label,
          nickname: account.nickname,
          account_type: account.account_type,
          kind: account.kind,
          status: account.status,
          last_four: account.last_four,
          current_balance_cents: account.current_balance_cents,
          available_balance_cents: account.available_balance_cents,
          included: account.included?,
          connection: account.mercury_connection&.label
        }.compact
      end

      def mixed_payee_json(mixed)
        { id: mixed.id, payee: mixed.match, match: mixed.match, made_by: mixed.made_by_name }
      end

      def rule_json(rule)
        { id: rule.id, payee: rule.match, filed_as: rule.filed_as, category_id: rule.category_id,
          income_from: (rule.other_income? ? "other" : rule.income_source_id),
          files_under: rule.label, made_by: rule.made_by_name }
      end
    end
  end
end
