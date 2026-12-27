# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc,
  :code, :oauth_state, :credential, :p256dh, :auth, :endpoint, :slices, :items, :note,
  # Whose money, how much and where it went (the one rule), and what people search for.
  :payee, :amount, :set_aside, :percent, :nickname, :search, /\Aq\z/
]
