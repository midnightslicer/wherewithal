require "test_helper"

class JobLogsTest < ActionDispatch::IntegrationTest
  test "an emailed sign-in link never reaches the log" do
    output = StringIO.new
    old, ActiveJob::Base.logger = ActiveJob::Base.logger, ActiveSupport::Logger.new(output)
    ActionMailer::MailDeliveryJob.perform_later("HearthAuth::SignInMailer", "sign_in_link", "deliver_now", args: [ "secret-token" ])
    assert_match "MailDeliveryJob", output.string
    assert_no_match "secret-token", output.string
  ensure
    ActiveJob::Base.logger = old
  end
end
