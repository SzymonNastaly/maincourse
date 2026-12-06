module Api
  module V1
    class DeviceTokensController < BaseController
      skip_before_action :set_current_cookbook!

      unless Rails.env.local?
        rate_limit to: 30, within: 3.minutes, only: :create, with: -> {
          render_api_error "rate_limited", error: "Too many device token requests. Try again later.", status: :too_many_requests
        }
      end

      def create
        token = params[:token].to_s
        provider = params[:provider].to_s.presence || "apns"
        environment = params[:environment].to_s.presence || "production"

        return if reject_invalid_registration!(token, provider, environment)

        store_time_zone(params[:time_zone])

        record = DeviceToken.register!(
          user: current_user,
          token: token,
          provider: provider,
          environment: environment,
          language: params[:language]
        )
        render json: {
          id: record.id,
          token: record.token,
          provider: record.provider,
          environment: record.environment,
          language: record.language
        }, status: :created
      rescue ActiveRecord::RecordInvalid
        render_api_error "invalid_request", error: "Invalid device token", status: :unprocessable_entity
      end

      def destroy
        registrations = DeviceToken.where(user_id: current_user.id, token: params[:token])
        registrations = registrations.where(provider: params[:provider]) if params[:provider].present?
        registrations.destroy_all
        head :no_content
      end

      private

      def reject_invalid_registration!(token, provider, environment)
        unless DeviceToken::PROVIDERS.include?(provider)
          render_api_error "invalid_request", error: "Invalid provider", status: :unprocessable_entity
          return true
        end

        unless DeviceToken::ENVIRONMENTS.include?(environment)
          render_api_error "invalid_request", error: "Invalid environment", status: :unprocessable_entity
          return true
        end

        if token.blank?
          render_api_error "invalid_request", error: "token is required", status: :unprocessable_entity
          return true
        end

        if token.length > DeviceToken::MAX_TOKEN_LENGTH || token.match?(DeviceToken::CONTROL_CHARS_PATTERN)
          render_api_error "invalid_request", error: "Invalid token", status: :unprocessable_entity
          return true
        end

        false
      end

      # The client sends an IANA identifier (e.g. "Europe/Zurich"). Unknown values are
      # ignored rather than rejected — a bad time zone should not block push
      # registration, it just means the user keeps the UTC default.
      def store_time_zone(value)
        identifier = value.to_s.strip
        return if identifier.blank?
        return unless ActiveSupport::TimeZone[identifier]

        current_user.update_column(:time_zone, identifier)
      end
    end
  end
end
