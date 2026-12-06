module Api
  module V1
    class SessionsController < BaseController
      skip_before_action :authenticate_with_token!, only: :create
      unless Rails.env.local?
        rate_limit to: 10, within: 3.minutes, only: :create, with: -> {
          render_api_error "rate_limited", error: "Too many login attempts. Try again later.", status: :too_many_requests
        }
      end

      def create
        user = User.authenticate_by(
          email_address: params[:email],
          password: params[:password]
        )

        if user
          authenticated_digest = user.password_digest
          token_pair = user.with_lock do
            next nil unless user.password_digest == authenticated_digest

            OnboardingResponse.link_to_user!(device_id: params[:onboarding_device_id], user: user)
            ApiToken.generate_for(user, name: params[:device_name])
          end
          if token_pair
            return render_authenticated_token_pair(user, *token_pair)
          end
        end

        render_api_error "invalid_credentials", error: "Invalid email or password", status: :unauthorized
      end

      def destroy
        current_api_token.revoke!
        render json: { message: "Logged out successfully" }, status: :ok
      end
    end
  end
end
