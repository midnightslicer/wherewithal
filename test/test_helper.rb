ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "hearth_auth/test_helpers"
require_relative "support/fake_mercury"
require_relative "support/fake_chat_completions"

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    fixtures :all

    # The keys a browser sends with a push subscription.
    def push_keys(browser = OpenSSL::PKey::EC.generate("prime256v1"))
      { p256dh: WebPush::Base64Url.encode(browser.public_key.to_octet_string(:uncompressed)),
        auth: WebPush::Base64Url.encode(SecureRandom.random_bytes(16)) }
    end
  end
end

# The VAPID key lives in tmp, not storage/, under test (generated once and
# shared by the parallel workers; PushKeys handles the race).
PushKeys.path = Rails.root.join("tmp/storage/.vapid_key")

# Push "not set up on this server" for the length of a block.
module PushKeys
  def self.stub_unavailable
    LOCK.synchronize do
      @saved = defined?(@key) ? [ @key ] : nil
      @key = nil
    end
    yield
  ensure
    LOCK.synchronize { @saved ? @key = @saved.first : remove_instance_variable(:@key) }
  end
end

# A stand-in for the push services: records each request PushSubscription
# would have sent and answers with the given status code.
class FakePushService
  attr_reader :requests

  def initialize(code = "201")
    @code = code
    @requests = []
  end

  def respond_with(code)
    @code = code
  end

  def call(uri, request)
    @requests << [ uri, request ]
    Net::HTTPResponse::CODE_TO_OBJ.fetch(@code).new("1.1", @code, "").tap do |response|
      response.instance_variable_set(:@body, "")
      response.instance_variable_set(:@read, true)
    end
  end

  def install
    PushSubscription.transport = self
    yield self
  ensure
    PushSubscription.transport = nil
  end
end

# Requests made by integration tests share the test's thread, so Current (the
# per-request cache of settings, user and budget) would leak from one
# request into the next and into the test's own assertions.
module ResetCurrentAfterRequest
  def process(...)
    super(...)
  ensure
    Current.reset
  end
end
ActionDispatch::Integration::Session.prepend(ResetCurrentAfterRequest)

class ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers
  include HearthAuth::Test::IntegrationHelpers # new_authenticator, register_passkey, sign_in_with_passkey
  include ActionView::RecordIdentifier

  # CSS selector for someone's card on the board, wall or family view.
  def card(user) = "##{dom_id(user, :person_card)}"
end

FakeAuthenticator = HearthAuth::Test::FakeAuthenticator
