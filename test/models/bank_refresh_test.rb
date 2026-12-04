require "test_helper"

# Mercury doesn't publish rate limits for its banking API, so: an
# automatic refresh every two hours, and one early refresh per round,
# which starts the two hours again.
class BankRefreshTest < ActiveSupport::TestCase
  setup do
    @budget = budgets(:smiths)
    @mercury = FakeMercury.new("/organization" => { "organization" => { "kind" => "personal" } })
  end

  test "one early refresh per round, and using it starts the clock again" do
    @budget.update_columns(synced_at: 30.minutes.ago, manual_refresh_available: true)
    refresh = @budget.refresh
    assert refresh.early_available?

    result = @mercury.install { refresh.early! }
    assert result.ok?
    assert_in_delta Time.current + 2.hours, @budget.reload.refresh.next_automatic_at, 5
    assert_not @budget.refresh.early_available?

    assert_no_difference -> { @mercury.requests.size } do
      assert_equal :used, @budget.refresh.early!.status
    end
  end

  test "the automatic refresh gives the early one back" do
    @budget.update_columns(synced_at: 3.hours.ago, manual_refresh_available: false)
    assert_includes BankRefresh.due, @budget
    @mercury.install { @budget.refresh.automatic! }
    assert @budget.reload.manual_refresh_available?
    assert_not_includes BankRefresh.due, @budget
  end

  test "two refreshes can't run at once" do
    @budget.update_columns(sync_started_at: 1.minute.ago)
    assert @budget.refresh.running?
    assert_equal :running, @mercury.install { @budget.refresh.automatic! }.status
  end
end
