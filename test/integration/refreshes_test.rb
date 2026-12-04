require "test_helper"

class RefreshesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { sign_in users(:member) }

  test "refresh now queues the early refresh" do
    assert_enqueued_with(job: BankRefreshJob, args: [ budgets(:smiths).id, { early: true } ]) do
      post bank_refresh_path
    end
    assert_redirected_to root_path
  end

  test "once it's used, it says when the next one is" do
    budgets(:smiths).update_columns(manual_refresh_available: false)
    assert_no_enqueued_jobs only: BankRefreshJob do
      post bank_refresh_path
    end
    follow_redirect!
    assert_select ".toast-body", /used this round's early refresh/
  end
end
