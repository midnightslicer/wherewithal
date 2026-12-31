# Tells Plaid to forget a bank that's been disconnected (/item/remove), which
# also ends its monthly charge. Its connection is gone by now, so the access
# token comes along, encrypted as it was in the database. If Plaid can't be
# reached it keeps trying for a day and a half.
class PlaidForgetJob < ApplicationJob
  queue_as :background

  ALREADY_GONE = %w[ITEM_NOT_FOUND ITEM_CONCURRENTLY_DELETED].freeze

  retry_on Plaid::Client::Error, wait: :polynomially_longer, attempts: 15
  # A token encrypted under other keys can never be read here, so retrying
  # would only keep it in the queue: drop it instead of failing forever.
  discard_on ActiveRecord::Encryption::Errors::Base do |_job, _error|
    Rails.logger.warn("PlaidForgetJob dropped: the token couldn't be read under this server's keys.")
  end

  def self.forget(access_token)
    perform_later(ActiveRecord::Encryption.encryptor.encrypt(access_token))
  end

  def perform(encrypted_token)
    Plaid::Client.new(ActiveRecord::Encryption.encryptor.decrypt(encrypted_token)).remove_item
  rescue Plaid::Client::Error => error
    raise unless ALREADY_GONE.include?(error.code)
  end
end
