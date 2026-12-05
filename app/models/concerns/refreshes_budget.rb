# Anything shown on the budget's pages: saving, changing or removing it
# asks everyone's open pages to refresh (Budget#broadcast_refresh, which is
# debounced, so a burst of changes is one refresh). Covers changes made
# from any page, the assistant and the console alike.
module RefreshesBudget
  extend ActiveSupport::Concern

  included do
    after_commit :refresh_budget_pages
  end

  private

  def refresh_budget_pages
    budget&.broadcast_refresh
  end
end
