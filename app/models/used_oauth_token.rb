class UsedOauthToken < ApplicationRecord
  validates :token_digest, presence: true
  validates :expires_at, presence: true
end
