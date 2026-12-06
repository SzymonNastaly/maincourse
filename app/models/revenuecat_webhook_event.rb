class RevenuecatWebhookEvent < ApplicationRecord
  validates :event_id, presence: true
  validates :event_type, presence: true
end
