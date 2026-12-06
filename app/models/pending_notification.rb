class PendingNotification < ApplicationRecord
  DEBOUNCE_WINDOW = 6.minutes

  CATEGORIES = %w[shopping_list meal_plan_activity].freeze
  ALLOWED_EVENT_KINDS = %w[shopping_added entry_added vote other].freeze

  belongs_to :cookbook
  belongs_to :recipient, class_name: "User"
  belongs_to :actor, class_name: "User"

  validates :category, inclusion: { in: CATEGORIES }

  # Records one or more events in the pending bucket for every other member of the cookbook.
  # Coalesces with any in-flight bucket so at most one DeliverPendingNotificationJob
  # is scheduled per (cookbook, recipient, actor, category) per DEBOUNCE_WINDOW.
  #
  # category: one of CATEGORIES
  # events:   an Array of small Hashes describing the events (used later to build the body)
  def self.record_events!(cookbook:, actor:, category:, events:)
    return if cookbook.personal?

    normalized_events = Array(events).map(&:as_json)
    return if normalized_events.empty?

    recipient_ids = cookbook.cookbook_memberships
                            .where.not(user_id: actor.id)
                            .joins(user: :device_tokens)
                            .merge(DeviceToken.active)
                            .distinct
                            .pluck(:user_id)
    return if recipient_ids.empty?

    recipient_ids.each do |recipient_id|
      append_events(
        cookbook_id: cookbook.id,
        recipient_id: recipient_id,
        actor_id: actor.id,
        category: category.to_s,
        events: normalized_events
      )
    end
  end

  def self.record_event!(cookbook:, actor:, category:, event:)
    record_events!(cookbook: cookbook, actor: actor, category: category, events: [ event ])
  end

  def self.append_events(cookbook_id:, recipient_id:, actor_id:, category:, events:)
    attempts = 0
    begin
      transaction do
        record = lock.find_or_initialize_by(
          cookbook_id: cookbook_id,
          recipient_id: recipient_id,
          actor_id: actor_id,
          category: category
        )

        record.payload = merged_payload(record.payload, events, category: category)

        should_schedule = record.delivery_scheduled_at.nil?
        record.delivery_scheduled_at = Time.current + DEBOUNCE_WINDOW if should_schedule
        record.save!

        if should_schedule
          DeliverPendingNotificationJob.set(wait: DEBOUNCE_WINDOW).perform_later(record.id)
        end
      end
    rescue ActiveRecord::RecordNotUnique
      attempts += 1
      retry if attempts < 2
      raise
    end
  end

  # Extracts bounded per-kind counters from either the current compact hash format
  # ({"counts" => {...}}) or a legacy array payload left in flight during deploy.
  def self.counts_from_payload(payload, category:)
    case payload
    when Hash
      counts_from_hash(payload)
    when Array
      counts_from_array(payload, category: category)
    else
      Hash.new(0)
    end
  end

  def self.merged_payload(existing_payload, events, category:)
    counts = counts_from_payload(existing_payload, category: category)
    events.each do |event|
      kind = event_kind_for(category, event.is_a?(Hash) ? event : {})
      counts[kind] += 1
    end
    { "counts" => counts.to_h }
  end
  private_class_method :merged_payload

  def self.counts_from_hash(payload)
    raw_counts = payload["counts"].is_a?(Hash) ? payload["counts"] : {}
    raw_counts.each_with_object(Hash.new(0)) do |(kind, count), acc|
      value = count.to_i
      next unless value.positive?

      key = ALLOWED_EVENT_KINDS.include?(kind.to_s) ? kind.to_s : "other"
      acc[key] += value
    end
  end
  private_class_method :counts_from_hash

  def self.counts_from_array(payload, category:)
    payload.each_with_object(Hash.new(0)) do |event, acc|
      kind = event_kind_for(category, event.is_a?(Hash) ? event : {})
      acc[kind] += 1
    end
  end
  private_class_method :counts_from_array

  def self.event_kind_for(category, event)
    raw_kind = event["kind"].to_s.presence
    return raw_kind if ALLOWED_EVENT_KINDS.include?(raw_kind)

    category.to_s == "shopping_list" ? "shopping_added" : "other"
  end
  private_class_method :event_kind_for
end
