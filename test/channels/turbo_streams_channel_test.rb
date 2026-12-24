require "test_helper"

# Signed stream names never expire, so a subscription is also checked
# against who's connected (ApplicationCable::StreamAuthorization).
class TurboStreamsChannelTest < ActionCable::Channel::TestCase
  tests Turbo::StreamsChannel

  setup do
    @member = users(:member)
    @budget = budgets(:smiths)
    stub_connection current_user: @member
  end

  test "members hear their budget and their own notifications" do
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name([ @budget, :members ])
    assert subscription.confirmed?
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name([ @member, :notifications ])
    assert subscription.confirmed?
  end

  test "a signed name is no use to someone who left, or for another person's toasts" do
    @member.budget_memberships.destroy_all
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name([ @budget, :members ])
    assert subscription.rejected?
    subscribe signed_stream_name: Turbo::StreamsChannel.signed_stream_name([ users(:admin), :notifications ])
    assert subscription.rejected?
  end

  test "leaving a budget, being signed out everywhere or a new password closes the connections already open" do
    theirs = "action_cable/#{@member.to_gid_param}"
    assert_broadcast_on(theirs, type: "disconnect", reconnect: true) { @member.budget_memberships.destroy_all }
    assert_broadcasts(theirs, 1) { @member.sign_out_everywhere! }
    assert_broadcasts(theirs, 1) { @member.update!(password: "a brand new password") }
    assert_no_broadcasts(theirs) { @member.update!(first_name: "Same") }
  end
end
