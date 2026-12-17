# What comes in (IncomeSource): one check and how often it comes, or
# income that varies, planned on a month they can count on or on what came
# in the month before.
module Api
  module V1
    class IncomeSourcesController < BaseController
      before_action :require_change!, except: [ :index, :show ]
      before_action :set_source, only: [ :show, :update, :destroy ]

      def index
        render json: { income_sources: current_budget.income_sources.map { income_source_json(_1) } }
      end

      def show
        render json: income_source_json(@source)
      end

      def create
        source = current_budget.income_sources.new(frequency: "monthly")
        assign(source)
        unless params.key?(:amount) || params.key?(:amount_cents)
          raise Refused, "Send amount (or amount_cents): one check, or for income that varies, a month they can count on."
        end

        source.save!
        tell_others("added #{source.name} to the income")
        render_done("Added #{source.name}: #{saved_text(source)}.", status: :created, income_source: income_source_json(source))
      end

      # Only what's sent changes.
      def update
        assign(@source)
        @source.save!
        tell_others("changed #{@source.name} in the income")
        render_done("Saved #{@source.name}: #{saved_text(@source)}.", income_source: income_source_json(@source))
      end

      def destroy
        @source.destroy!
        tell_others("took #{@source.name} off the income")
        render_done("Took #{@source.name} off the income.")
      end

      private

      def set_source
        @source = find!(current_budget.income_sources, params[:id], "income source")
      end

      # name, amount, frequency, plans_on.
      def assign(source)
        source.name = params[:name].to_s if params.key?(:name)
        amount = money_param(:amount)
        source.amount = amount if amount
        if params.key?(:frequency)
          unless IncomeSource::FREQUENCIES.key?(params[:frequency])
            raise Refused, "frequency must be one of #{IncomeSource::FREQUENCIES.keys.join(', ')}."
          end

          source.frequency = params[:frequency]
        end
        return unless params.key?(:plans_on)
        raise Refused, "plans_on must be amount or last_month." unless IncomeSource::PLANS_ON.include?(params[:plans_on])

        source.plans_on = params[:plans_on]
      end

      def saved_text(source)
        if source.follows_last_month?
          "it varies, planning on what came in the month before (#{money(source.planned_cents_in(Date.current))} this month)"
        elsif source.varies?
          "it varies, counting on #{money(source.monthly_cents)} a month"
        else
          "#{money(source.amount_cents)} #{source.frequency_label.downcase}, about #{money(source.monthly_cents)} a month"
        end
      end
    end
  end
end
