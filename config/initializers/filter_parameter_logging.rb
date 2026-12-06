# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :authorization_code, :nonce, :transaction_id, :android_transaction,
  :exchange_code, :code_verifier, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# Filter sensitive headers and capability-token URLs from redirect logs
Rails.application.config.filter_redirect += [
  "authorization",
  "/passwords/",
  "/invite/",
  "/invitations/",
  "/device_tokens/"
]
