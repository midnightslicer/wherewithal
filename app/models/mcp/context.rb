# What an MCP tool runs as: the ApiKey behind the request, its budget and
# its person. Tools take their arguments from the client and use this for
# everything else (lookups stay on the one budget, money stays in cents),
# the same way Api::V1::BaseController does for the REST API.
module Mcp
  # A request that can't be done: said back as a tool error, nothing saved.
  class Refused < StandardError; end

  class Context
    attr_reader :api_key, :budget, :user

    def initialize(server_context)
      auth_info = server_context.is_a?(Hash) ? server_context[:auth_info] : server_context&.auth_info
      claims = auth_info&.claims || {}
      @api_key = ApiKey.includes(:budget, :user).find_by(id: claims[:api_key_id] || claims["api_key_id"])
      @budget = api_key&.budget
      @user = api_key&.user
    end

    def agent_name = api_key.name

    # Runs the tool on the budget's clock, as the key's person. Refusals and
    # validation failures become tool errors (isError), not protocol errors.
    def handle
      raise Refused, "That key doesn't work: it was turned off, or its person left the budget. Make a new one on the Agents page." unless api_key

      api_key.touch_used!
      Current.user = user
      Current.budget = budget
      Time.use_zone(budget.zone || Time.zone_default) { yield self }
    rescue Refused => error
      error_response(error.message)
    rescue ActiveRecord::RecordInvalid => error
      error_response("Nothing was saved: #{error.record.errors.full_messages.to_sentence}.")
    end

    def require_change!
      return if api_key.can_change?

      raise Refused, "This key can only read. Make one that can change the budget on the Agents page."
    end

    # A tool answer: a plain sentence for the person, plus the data as
    # structuredContent for the model to work with.
    def ok(message, **data)
      MCP::Tool::Response.new([ { type: "text", text: message } ], structured_content: data)
    end

    def error_response(message)
      MCP::Tool::Response.new([ { type: "text", text: message } ], error: true)
    end

    # ----- Reading what was sent -----

    def find!(scope, id, what)
      found = scope.loaded? ? scope.find { _1.id == id.to_s.to_i } : scope.find_by(id: id)
      found or raise Refused, "No #{what} #{id} in this budget."
    end

    # "2026-11" or "current" (also when left out).
    def month_arg(value)
      return Date.current.beginning_of_month if value.blank? || value.to_s == "current"

      month = Date.strptime(value.to_s, "%Y-%m")
      raise Refused, "#{value} is too far from today." unless (Date.current << 120..Date.current >> 24).cover?(month)

      month
    rescue Date::Error
      raise Refused, "#{value} isn't a month like 2026-11."
    end

    # Money from `amount` ("$1,250.50" or dollars) or `amount_cents`
    # (an integer), as cents. Nil when neither was sent.
    def cents_for(args, name = :amount)
      cents_key = "#{name}_cents".to_sym
      cents = args[cents_key] if args.key?(cents_key)
      cents = args[cents_key.to_s] if cents.nil? && args.key?(cents_key.to_s)
      if !cents.nil?
        raise Refused, "#{name}_cents must be a whole number of cents, like 125050." unless cents.to_s.match?(/\A-?\d+\z/)

        return cents.to_i
      end
      amount = args[name] if args.key?(name)
      amount = args[name.to_s] if amount.nil? && args.key?(name.to_s)
      return if amount.nil?

      cents = Money.parse(amount.to_s)
      raise Refused, "amount isn't an amount we can read (try 12 or $12.50)." if cents.nil?

      cents
    end

    def date_arg(value, name = :date)
      return nil if value.blank?

      Date.iso8601(value.to_s)
    rescue Date::Error
      raise Refused, "#{name} isn't a date like 2026-11-24."
    end

    # Where a plan change starts (`month`, this month unless it's sent)
    # and how far it reaches (`applies`: "on" or "only"), as the API does.
    def plan_month_for(item, month:, applies:)
      month ||= Date.current.beginning_of_month
      raise Refused, "#{month.strftime('%B %Y')} is too far from today: two years either way." unless (Date.current << 24..Date.current >> 24).cover?(month)
      raise Refused, "applies must be on (from that month on) or only (that month alone)." if applies && !Planned::APPLIES.include?(applies)
      raise Refused, "#{month.strftime('%B %Y')} is over, so only that month can change. Send applies: only." if month < Date.current.beginning_of_month && applies == "on"

      item.plan_month = month
      item.applies = applies || ("only" unless month == Date.current.beginning_of_month)
      item
    end

    def applies_text(item)
      if item.applies == "only" then ", just for #{item.plan_month.strftime('%B %Y')}"
      elsif item.plan_month > Date.current then ", from #{item.plan_month.strftime('%B %Y')} on"
      end
    end

    # Where to file something: [as, category, income_from]. Callers deal
    # with "unsorted" first.
    def filing_target(file_as, category_id, income_from)
      file_as = file_as.to_s
      unless BankTransaction::FILED_AS.include?(file_as)
        raise Refused, "file_as must be category (with category_id), income or transfer, or unsorted to put it back in the tray."
      end

      category = find!(budget.categories, category_id, "category") if file_as == "category"
      if file_as == "income" && income_from.present?
        income_from = income_from.to_s == "other" ? :other : find!(budget.income_sources, income_from, "income source")
      else
        income_from = nil
      end
      [ file_as, category, income_from ]
    end

    # Files one transaction (and, with `remember`, the rest of the tray
    # from the same payee). Returns [how many more, rule made?, mixed?].
    def file_one(transaction, as, category, income_from, remember:)
      transaction.file!(as: as, category: category, income_from: income_from, by: user, via: "agent", agent: agent_name)
      return [ 0, false, true ] if remember && transaction.mixed_payee

      rule = FilingRule.learn(transaction, by: user, agent: agent_name) if remember
      return [ 0, false, false ] unless rule

      [ FilingRule.apply(budget, budget.unsorted_transactions), true, false ]
    end

    def after_filing
      BudgetAlerts.new(budget).after_filing
      budget.broadcast_refresh
    end

    # Tells the others on the budget, as the API does ("Hermes added
    # Haircuts to the plan"). Not the key's person: their agent did it.
    def tell_others(what, path: "/plan", tag: "plan-#{budget.id}")
      budget.notify_members(except: user, category: "budget_changes", path: path, tag: tag,
                            title: "#{agent_name} #{what}")
    end

    # ----- What's sent back -----

    def money(cents) = Money.format(cents)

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
        filed_as: transaction.filed_as,
        category_id: transaction.single_category&.id,
        income_from: (transaction.other_income? ? "other" : transaction.income_source_id),
        slices: transaction.slices.sort_by { [ _1.position, _1.id ] }.map { slice_json(_1) },
        split: transaction.split?,
        refund_of_id: transaction.refund_of_id,
        mixed_payee: transaction.mixed_payee,
        filed_under: transaction.filing_label,
        filed_via: transaction.filed_via,
        filed_by: transaction.filed_by_name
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

    def income_source_json(source, received: nil, sources: nil)
      {
        id: source.id,
        name: source.name,
        amount_cents: source.amount_cents,
        frequency: source.frequency,
        frequency_label: source.frequency_label,
        plans_on: (source.plans_on if source.varies?),
        monthly_cents: source.monthly_cents,
        this_month_cents: source.brings_cents_in(Date.current.beginning_of_month, received: received || IncomeReceived.new(budget, [ Date.current.prev_month, Date.current ]), sources: sources)
      }.compact
    end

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
        connection: account.connection&.label
      }.compact
    end

    def month_json(plan)
      {
        month: plan.month.strftime("%Y-%m"),
        label: plan.label,
        current: plan.current?,
        income: {
          planned_cents: plan.income_planned_cents,
          usual_cents: plan.income_usual_cents,
          set_by_hand: plan.set_by_hand.present?,
          received_cents: plan.income_received_cents,
          other_cents: plan.other_income_cents,
          extra_cents: plan.extra_cents,
          varies: plan.varies?
        },
        planned_cents: plan.planned_cents,
        left_to_plan_cents: plan.left_to_plan_cents,
        spent_cents: plan.spent_cents,
        trimmed_for_lean_month_cents: plan.trimmed_cents,
        unsorted_count: plan.unsorted_count,
        income_sources: plan.income_sources.map { |source|
          { id: source.id, name: source.name, this_month_cents: plan.income_from(source),
            received_cents: plan.income_received_from(source) }
        },
        categories: plan.lines.map { |line| line_json(line, plan.month) }
      }
    end

    def line_json(line, month)
      category = line.category
      {
        id: category.id,
        name: category.name,
        in_plan: (false unless line.in_plan?),
        must_pay: category.essential?,
        plan_type: category.plan_type,
        plan: plan_text(category),
        planned_cents: line.planned_cents,
        carried_in_cents: (line.carried_cents if category.carries?),
        available_cents: line.available_cents,
        spent_cents: line.spent_cents,
        left_cents: line.left_cents,
        over: line.over?,
        wanted_cents: (line.wanted_cents if line.trimmed?),
        due_month: (line.due_on&.strftime("%Y-%m") if category.bill?),
        due_this_month: (category.due_in?(month) if category.bill?)
      }.compact
    end

    # Assigns a category's plan from tool arguments, only what's sent.
    # `args` uses the API's names: amount/amount_cents, percent, must_pay…
    def assign_category(category, args)
      category.name = args[:name].to_s if args.key?(:name)
      category.essential = args[:must_pay] if args.key?(:must_pay)
      if args.key?(:plan_type)
        raise Refused, "plan_type must be one of #{Category::PLAN_TYPES.join(', ')}." unless Category::PLAN_TYPES.include?(args[:plan_type].to_s)

        category.plan_type = args[:plan_type].to_s
      end
      cents = cents_for(args)
      category.amount = Money.format_plain(cents) if cents
      category.percent = args[:percent].to_s if args.key?(:percent)
      category.every_months = args[:every_months].to_i if args.key?(:every_months)
      category.due_month = args[:due_month].to_s if args.key?(:due_month)
      set_aside = cents_for(args, :set_aside)
      category.set_aside = Money.format_plain(set_aside) if set_aside && category.plan_type_was != "bill"
      category.carry_over = args[:carry_over] if args.key?(:carry_over)
      category.round_up = args[:round_up] if args.key?(:round_up)
      if (category.new_record? || !category.on_plan?) && cents.nil? && !args.key?(:percent) && !category.percent?
        raise Refused, "Send amount (or amount_cents): #{category.bill? ? 'the whole bill' : 'what it gets a month'}."
      end
      if category.percent? && category.percent_bps.zero? && !args.key?(:percent)
        raise Refused, "Send percent: the share of income it gets, like 10."
      end
      category
    end

    # Assigns an income source's plan from tool arguments, only what's sent.
    def assign_income_source(source, args)
      source.name = args[:name].to_s if args.key?(:name)
      cents = cents_for(args)
      source.amount = Money.format_plain(cents) if cents
      if args.key?(:frequency)
        raise Refused, "frequency must be one of #{IncomeSource::FREQUENCIES.keys.join(', ')}." unless IncomeSource::FREQUENCIES.key?(args[:frequency].to_s)

        source.frequency = args[:frequency].to_s
      end
      if args.key?(:plans_on)
        raise Refused, "plans_on must be amount or last_month." unless IncomeSource::PLANS_ON.include?(args[:plans_on].to_s)

        source.plans_on = args[:plans_on].to_s
      end
      source
    end

    def saved_text(source)
      if source.counts_on_nothing?
        "nothing to count on, so what comes in adds to its month"
      elsif source.follows_last_month?
        "it varies, planning on what came in the month before (#{money(source.planned_cents_in(Date.current))} this month)"
      elsif source.varies?
        "it varies, counting on #{money(source.monthly_cents)} a month"
      else
        "#{money(source.amount_cents)} #{source.frequency_label.downcase}, about #{money(source.monthly_cents)} a month"
      end
    end
  end
end
