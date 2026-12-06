module Api
  module V1
    module Webhooks
      class RevenuecatController < BaseController
        ENTITLEMENT_EVENT_TYPES = %w[
          INITIAL_PURCHASE
          RENEWAL
          CANCELLATION
          UNCANCELLATION
          NON_RENEWING_PURCHASE
          SUBSCRIPTION_PAUSED
          EXPIRATION
          BILLING_ISSUE
          PRODUCT_CHANGE
          TEMPORARY_ENTITLEMENT_GRANT
          REFUND_REVERSED
          SUBSCRIPTION_EXTENDED
        ].freeze
        TRANSFER_EVENT_TYPE = "TRANSFER"
        CANONICAL_USER_ID_PATTERN = /\A[1-9]\d*\z/

        before_action :verify_authorization

        def create
          event = params[:event]
          return head :ok unless event.is_a?(ActionController::Parameters)

          event_type = event[:type].to_s
          raw_timestamp = event[:event_timestamp_ms]
          event_timestamp_ms = parse_timestamp_ms(raw_timestamp)
          return head :ok if raw_timestamp.present? && event_timestamp_ms.nil?

          raw_event_id = event[:id]
          event_id = (raw_event_id.is_a?(String) || raw_event_id.is_a?(Integer)) ? raw_event_id.to_s.presence : nil

          if event_type == TRANSFER_EVENT_TYPE
            handle_transfer(event, event_id:, event_type:, event_timestamp_ms:)
          elsif ENTITLEMENT_EVENT_TYPES.include?(event_type)
            handle_entitlement_event(event, event_id:, event_type:, event_timestamp_ms:)
          end

          head :ok
        rescue ActiveRecord::RecordNotUnique
          head :ok
        end

        private

        def handle_entitlement_event(event, event_id:, event_type:, event_timestamp_ms:)
          user = find_canonical_user(event[:app_user_id])
          return unless user

          user.with_lock do
            record_webhook_event!(event_id:, event_type:, event_timestamp_ms:)
            next if stale_event?(user, event_timestamp_ms)

            update_user_entitlement!(user, pro: entitlement_active?(event), event_timestamp_ms:)
          end
        end

        def handle_transfer(event, event_id:, event_type:, event_timestamp_ms:)
          from_users = Array(event[:transferred_from]).filter_map { |id| find_canonical_user(id) }
          to_users = Array(event[:transferred_to]).filter_map { |id| find_canonical_user(id) }
          from_ids = from_users.map(&:id)
          to_ids = to_users.map(&:id)
          users = (from_users + to_users).uniq(&:id).sort_by(&:id)
          return if users.empty?

          ActiveRecord::Base.transaction do
            record_webhook_event!(event_id:, event_type:, event_timestamp_ms:)

            users.each(&:lock!)

            # Real RevenueCat TRANSFER payloads omit entitlement_ids/expiration_at_ms;
            # derive transferred Pro state from the locked source users when absent.
            transferred_pro = if event[:entitlement_ids].is_a?(Array)
              entitlement_active?(event)
            else
              users.any? { |user| from_ids.include?(user.id) && user.pro? }
            end

            users.each do |user|
              next if stale_event?(user, event_timestamp_ms)

              target_pro = to_ids.include?(user.id) ? (user.pro? || transferred_pro) : false
              update_user_entitlement!(user, pro: target_pro, event_timestamp_ms:)
            end
          end
        end

        def find_canonical_user(raw_id)
          id = case raw_id
          when Integer
            raw_id if raw_id.positive?
          when String
            raw_id.to_i if CANONICAL_USER_ID_PATTERN.match?(raw_id)
          end
          return nil unless id

          User.find_by(id: id)
        end

        def verify_authorization
          expected = webhook_secret
          if expected.blank?
            Rails.logger.warn("RevenueCat webhook rejected: webhook secret is not configured")
            head :service_unavailable
            return
          end

          provided = request.headers["Authorization"].to_s
          unless ActiveSupport::SecurityUtils.secure_compare(provided, expected)
            head :unauthorized
          end
        end

        def webhook_secret
          ENV["REVENUECAT_WEBHOOK_SECRET"].presence ||
            Rails.application.credentials.dig(:revenuecat, :webhook_secret).presence
        end

        def entitlement_active?(event)
          entitlement_ids = event[:entitlement_ids]
          return false unless entitlement_ids.is_a?(Array) && entitlement_ids.include?("Hauptgang Pro")

          raw_expiration = event[:expiration_at_ms]
          return true if raw_expiration.blank? # Lifetime entitlement

          expiration_ms = parse_timestamp_ms(raw_expiration)
          return false if expiration_ms.nil?

          Time.at(expiration_ms / 1000.0) > Time.current
        end

        def parse_timestamp_ms(value)
          return nil if value.blank?

          Integer(value)
        rescue ArgumentError, TypeError
          nil
        end

        def record_webhook_event!(event_id:, event_type:, event_timestamp_ms:)
          return if event_id.blank?

          RevenuecatWebhookEvent.create!(
            event_id:,
            event_type:,
            event_timestamp_ms:
          )
        end

        def stale_event?(user, event_timestamp_ms)
          return false if event_timestamp_ms.nil?

          user.revenuecat_last_event_at_ms.present? &&
            event_timestamp_ms < user.revenuecat_last_event_at_ms
        end

        def update_user_entitlement!(user, pro:, event_timestamp_ms:)
          attributes = { pro: }
          if event_timestamp_ms.present? &&
              (user.revenuecat_last_event_at_ms.nil? || event_timestamp_ms > user.revenuecat_last_event_at_ms)
            attributes[:revenuecat_last_event_at_ms] = event_timestamp_ms
          end
          user.update!(attributes)
        end
      end
    end
  end
end
