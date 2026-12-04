class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp, web push, badges, import maps,
  # CSS nesting, and CSS :has.
  allow_browser versions: :modern

  before_action :require_setup
  before_action :set_current_context
  before_action :switch_budget_from_link
  around_action :use_budget_time_zone

  helper_method :current_budget, :app_name

  private

  # First-run gate: until the first account exists, every page leads to the
  # setup wizard.
  def require_setup
    redirect_to setup_path unless User.exists?
  rescue ActiveRecord::NoDatabaseError, ActiveRecord::ConnectionNotEstablished, ActiveRecord::StatementInvalid
    redirect_to setup_path
  end

  def set_current_context
    Current.user = current_user
    return unless current_user

    budget = current_user.budgets.find_by(id: session[:current_budget_id]) if session[:current_budget_id]
    Current.budget = budget || current_user.budgets.order(:id).first
    session[:current_budget_id] = Current.budget&.id
  end

  def current_budget
    Current.budget
  end

  # Notification links carry ?budget=<id> (Notifier.link), so tapping one
  # opens the budget it's about. Only one of the person's own budgets is
  # switched to; any other id is ignored. Either way the page reloads at
  # its clean address.
  def switch_budget_from_link
    id = params[:budget]
    return unless id.is_a?(String) && request.get? && Current.user

    budget = Current.user.budgets.find_by(id: id)
    if budget
      session[:current_budget_id] = budget.id
      Current.budget = budget
    end
    return unless request.format.html?

    # Squeezed: "//plan" routes to /plan, but as a Location it would be
    # protocol-relative, i.e. another site.
    path = request.path.squeeze("/")
    query = request.query_parameters.except("budget")
    redirect_to(query.empty? ? path : "#{path}?#{query.to_query}")
  end

  # Every request runs on the budget's clock (set on the Budget page), so
  # "this month" is the same month for everyone on it. Until one is set,
  # the browser's own zone (a `tz` cookie from application.js), then UTC.
  def use_budget_time_zone(&)
    Time.use_zone(current_budget&.zone || browser_time_zone || Time.zone_default, &)
  end

  def browser_time_zone
    ActiveSupport::TimeZone[cookies[:tz].to_s] if cookies[:tz].present?
  rescue ArgumentError, TZInfo::InvalidTimezoneIdentifier
    nil
  end

  def app_name
    AppSettings.app_name
  end

  def require_budget!
    return if current_budget

    redirect_to current_user&.can_start_budgets? ? new_budget_path : no_budget_path
  end

  # Not there, or not yours to see: the 404 page (public/404.html) for a
  # browser, a bare 404 for anything else (fetch, Turbo Stream, JSON).
  def not_found
    if request.format == :html # not html?, which a Turbo Stream request also passes
      render file: Rails.public_path.join("404.html"), status: :not_found, layout: false, content_type: "text/html"
    else
      head :not_found
    end
  end

  def require_admin!
    not_found unless current_user&.admin?
  end

  # Passkey ceremonies: the relying party is whatever origin the person is
  # actually on, which is also what their browser will bind the passkey to.
  def relying_party
    WebAuthn::RelyingParty.new(id: request.host, origin: request.base_url, name: app_name)
  end

  # Ceremony state lives in the session for a few minutes: the challenge the
  # browser must sign, plus anything else the ceremony needs.
  CEREMONY_TTL = 5.minutes

  def start_ceremony(key, **data)
    challenge = WebAuthn::RelyingParty.challenge
    session[key] = data.transform_keys(&:to_s).merge("challenge" => challenge, "at" => Time.current.to_i)
    challenge
  end

  def finish_ceremony(key)
    state = session.delete(key)
    raise WebAuthn::Error, "passkey request expired; please try again" unless state.is_a?(Hash) &&
      Time.at(state["at"].to_i) > CEREMONY_TTL.ago
    state
  end

  # The credential arrives either as a JSON body field or, from a regular
  # form post, as a JSON string in a hidden field.
  def credential_param(key = :credential)
    value = params[key]
    credential =
      if value.is_a?(String) then JSON.parse(value)
      elsif value.respond_to?(:to_unsafe_h) then value.to_unsafe_h
      end
    raise WebAuthn::Error, "missing passkey response" unless credential.is_a?(Hash)

    credential
  rescue JSON::ParserError
    raise WebAuthn::Error, "malformed passkey response"
  end

  def render_json_error(message, status: :unprocessable_content)
    render json: { error: message }, status: status
  end

  def rate_limited_json
    render_json_error("Too many attempts. Wait a minute and try again.", status: :too_many_requests)
  end
end
