require "test_helper"

# The admin decides how many budgets there are; each budget holds up to
# Budget::MAX_PEOPLE people.
class BudgetLimitsTest < ActionDispatch::IntegrationTest
  setup { @smiths = budgets(:smiths) }

  test "someone an admin invited can start #{User::BUDGET_ALLOWANCE} budgets, counting the one they set up; their invitees none" do
    invitation = Invitation.create!(invited_by: users(:admin)) # a budget of their own
    post join_invitation_path(invitation.raw_token), params: { budget_name: "Brother's", user: {
      first_name: "Bro", email: "bro@example.com", password: "a-long-password-1", password_confirmation: "a-long-password-1" } }
    bro = User.find_by!(email: "bro@example.com")
    assert_equal [ User::BUDGET_ALLOWANCE, [ "Brother's" ] ], [ bro.budget_allowance, bro.started_budgets.map(&:name) ]

    (User::BUDGET_ALLOWANCE - 1).times do |n|
      assert_difference -> { Budget.count } do
        post budget_path, params: { budget: { name: "Side #{n}" } }
      end
    end
    assert_equal User::BUDGET_ALLOWANCE, bro.started_budgets.count

    # The limit stays out of sight until it's reached.
    get root_path
    assert_select ".user-menu a[href=?]", new_budget_path
    assert_no_difference -> { Budget.count } do
      post budget_path, params: { budget: { name: "One too many" } }
    end
    assert_match "You've started #{User::BUDGET_ALLOWANCE} budgets", flash[:alert]

    # Leaving one doesn't give a start back.
    bro.budget_memberships.joins(:budget).find_by!(budgets: { name: "Side 0" }).destroy!
    assert_not bro.reload.can_start_budgets?

    # Who he invites can't start any.
    friend_invite = Budget.find_by!(name: "Brother's").invitations.create!(invited_by: bro)
    delete destroy_user_session_path
    post join_invitation_path(friend_invite.raw_token), params: { user: {
      first_name: "Pal", email: "pal@example.com", password: "a-long-password-1", password_confirmation: "a-long-password-1" } }
    assert_equal 0, User.find_by!(email: "pal@example.com").budget_allowance
    get new_budget_path
    assert_response :not_found
  end

  test "only admins and their invitees can start a budget" do
    sign_in users(:member)
    get root_path
    assert_select ".user-menu a[href=?]", new_budget_path, count: 0
    get new_budget_path
    assert_response :not_found
    assert_no_difference -> { Budget.count } do
      post budget_path, params: { budget: { name: "Side hustle" } }
    end
    assert_response :not_found

    sign_in users(:admin)
    get root_path
    assert_select ".user-menu a[href=?]", new_budget_path
    assert_difference -> { Budget.count } do
      post budget_path, params: { budget: { name: "Side hustle" } }
    end
  end

  test "a budget takes up to #{Budget::MAX_PEOPLE} people, open invitations included" do
    sign_in users(:member)
    taken = @smiths.places_taken # the two people on it
    (Budget::MAX_PEOPLE - taken - 1).times { |n| @smiths.invitations.create!(email: "kid#{n}@example.com", invited_by: users(:member)) }

    get budget_path
    assert_no_match(/Room for|more people|a budget can have/, response.body) # the limit isn't shown
    post budget_invitations_path, params: { invitation: { email: "last@example.com" } }
    assert_redirected_to budget_invitation_path(@smiths.invitations.order(:id).last)
    assert @smiths.reload.full?

    get new_budget_invitation_path
    assert_redirected_to budget_path
    assert_no_difference -> { Invitation.count } do
      post budget_invitations_path, params: { invitation: { email: "one-more@example.com" } }
    end
    assert_match "is full: a budget can have #{Budget::MAX_PEOPLE} people", flash[:alert]

    # Taking an invitation back makes room again.
    delete budget_invitation_path(@smiths.invitations.order(:id).last)
    assert_not @smiths.reload.full?
  end

  test "an admin can't put a full budget past the limit either" do
    (Budget::MAX_PEOPLE - @smiths.places_taken).times { |n| @smiths.invitations.create!(email: "p#{n}@example.com") }
    invitation = Invitation.new(budget: @smiths, email: "extra@example.com")
    assert_not invitation.save
    assert_match "already has #{Budget::MAX_PEOPLE} people", invitation.errors.full_messages.first
    assert Invitation.new(email: "own@example.com").save # a budget of their own is always fine
  end
end
