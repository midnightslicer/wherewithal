require "test_helper"

class AccountMenuTest < ActionDispatch::IntegrationTest
  setup { @smiths = budgets(:smiths) }

  test "the avatar menu holds the account and sign-out links, plus Admin for admins" do
    sign_in users(:member)
    get root_path
    assert_select ".user-menu .user-menu-header", text: /Member User/
    assert_select ".user-menu a[href=?]", account_root_path
    assert_select ".user-menu a[href=?]", agents_path
    assert_select ".user-menu form[action=?]", destroy_user_session_path
    assert_select "a[href=?]", admin_root_path, count: 0

    sign_out users(:member)
    sign_in users(:admin)
    get root_path
    assert_select ".user-menu a[href=?]", admin_root_path
    assert_select ".nav-links a[href=?]", admin_root_path, count: 0
  end

  test "the budget switcher lives in the avatar menu, only when there is another budget" do
    sign_in users(:member)
    get root_path
    assert_select ".budget-switch", count: 0

    users(:member).budgets << Budget.create!(name: "Second budget")
    get root_path
    assert_select ".user-menu-panel form.budget-switch[action='#{switch_budget_path}']"
    assert_select ".nav-inner > .budget-switch", count: 0
    assert_select ".user-menu-panel .budget-switch select[name='budget_id'] option", 2
    assert_select ".user-menu-panel .budget-switch select[name='budget_id'] option[selected]", text: "The Smiths"
  end

  test "the main pages are in the top nav and, for phones, the tab bar, with the current one marked" do
    sign_in users(:member)
    get plan_path
    assert_select ".nav-links a", count: 2 # the month is the brand up there
    assert_select ".tab-bar[data-controller=tab-bar] .tab-bar-link", count: 3
    assert_select ".tab-bar a[href=?]", bank_accounts_path, count: 0
    assert_select ".user-menu a[href=?]", bank_accounts_path, text: "Banks"
    assert_select ".tab-bar a[href=?]", root_path, text: "Month"
    assert_select ".tab-bar a[aria-current=page]", count: 1, text: "Plan"

    sign_out users(:member)
    get new_user_session_path
    assert_select ".tab-bar", count: 0
  end
end
