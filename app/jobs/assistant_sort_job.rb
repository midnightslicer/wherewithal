# The assistant sorting a budget's tray: asked for from the Month page
# (user_id set), or on new transactions when the budget lets it
# (BankRefresh#after_import).
class AssistantSortJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: ->(budget_id, *) { "assistant-sort-#{budget_id}" }, on_conflict: :discard

  def perform(budget_id, user_id = nil)
    budget = Budget.find_by(id: budget_id)
    return unless budget && Assistant.available_for?(budget)

    user = budget.users.find_by(id: user_id) if user_id
    filed = Assistant::Sorter.new(budget, user: user).call
    budget.broadcast_refresh
    if user
      Notifier.notify(user, category: "new_transactions", budget: budget, path: "/", tag: "assistant-sort-#{budget.id}",
                      title: filed.any? ? "The assistant filed #{filed.size} #{'transaction'.pluralize(filed.size)}" : "The assistant left the tray for you",
                      body: filed.any? ? "The rest it wasn't sure of are still in the tray." : "It wasn't sure enough about any of them.")
    elsif filed.any?
      # On its own after a refresh: everyone hears what it filed (what it
      # left is already announced as waiting in the tray).
      budget.notify_members(category: "new_transactions", path: "/activity?show=assistant", tag: "assistant-sort-#{budget.id}",
                            title: "The assistant filed #{filed.size} new #{'transaction'.pluralize(filed.size)}",
                            body: filed.first(3).join(" ") + (filed.size > 3 ? " And #{filed.size - 3} more." : ""))
    end
  rescue Assistant::Error => error
    Rails.logger.warn("Assistant sorting #{budget_id} failed: #{error.message}")
    Notifier.notify(user, category: "new_transactions", budget: budget, title: "The assistant couldn't sort the tray", body: error.message, path: "/", tag: "assistant-sort-#{budget.id}") if user
  end
end
