# For pages that only make sense inside the current budget: signed in, a
# budget chosen, and records looked up through it (another budget's id is
# a 404, never a 403).
module BudgetScoped
  extend ActiveSupport::Concern

  included do
    before_action :authenticate_user!
    before_action :require_budget!
  end
end
