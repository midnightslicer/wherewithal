require "test_helper"

class ActivityTest < ActionDispatch::IntegrationTest
  setup { sign_in users(:member) }

  test "Activity says who filed each transaction" do
    kroger = bank_transactions(:kroger)
    get bank_transactions_path(month: kroger.occurred_on.strftime("%Y-%m"))
    assert_select "##{dom_id(kroger)} .item-meta", text: /\bby\b/, count: 0

    kroger.file!(as: "category", category: categories(:groceries), by: users(:member))
    get bank_transactions_path(month: kroger.occurred_on.strftime("%Y-%m"))
    assert_select "##{dom_id(kroger)} .item-meta span", "by Member"

    kroger.file!(as: "category", category: categories(:groceries), by: users(:member), via: "agent", agent: "Hermes")
    get bank_transactions_path(month: kroger.occurred_on.strftime("%Y-%m"))
    assert_select "##{dom_id(kroger)} .item-meta span", "by Hermes"

    kroger.file!(as: "income", via: "rule")
    get bank_transactions_path(month: kroger.occurred_on.strftime("%Y-%m"))
    assert_select "##{dom_id(kroger)} .item-meta span", "by a rule"
  end
end
