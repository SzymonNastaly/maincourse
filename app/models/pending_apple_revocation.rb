class PendingAppleRevocation < ApplicationRecord
  MAX_ATTEMPTS = 10
  MAX_AGE = 7.days

  encrypts :refresh_token

  validates :refresh_token, presence: true
  validates :client_id, presence: true
end
