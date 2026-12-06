require "omniauth/strategies/apple"

module OmniAuth
  module Strategies
    class MainCourseApple < Apple
      option :name, "apple"

      def request_phase
        response = super
        state = session["omniauth.state"]
        if state.present?
          handle = request.params["android_transaction"].to_s.presence
          session["apple_oauth_flow"] = {
            "state" => state,
            "flow" => handle ? "android" : "web",
            "android_transaction" => handle,
            "allow_account_creation" => request.params["allow_account_creation"].to_s == "true"
          }
        end
        if request.GET["android_transaction"].to_s.present?
          response[1]["Cache-Control"] = "no-store"
          response[1]["Referrer-Policy"] = "no-referrer"
        end
        response
      end

      def callback_phase
        flow = session.delete("apple_oauth_flow")
        env["maincourse.apple_oauth_flow"] = flow if flow.is_a?(Hash)
        android_handoff = android_handoff?
        super
      ensure
        if android_handoff
          session.delete("omniauth.state")
          session.delete("omniauth.nonce")
        end
      end

      private
        def verify_claims!(id_token)
          super
          verify_nonce!(id_token) if android_handoff? && !id_token[:nonce_supported]
        end

        def android_handoff?
          flow = env["maincourse.apple_oauth_flow"]
          return flow["flow"] == "android" if flow.is_a?(Hash) && flow["flow"].present?

          env.fetch("omniauth.params", {})["android_transaction"].to_s.present?
        end
    end
  end
end
