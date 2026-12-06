module AuthorizationServer
  class AuthorizationsController < Doorkeeper::AuthorizationsController
    layout "authentication"

    # The consent screen must never be framed: one click on Allow grants access.
    # Clear form-action here because OAuth consent redirects to the client's
    # redirect_uri (e.g. claude.ai or a loopback port for Claude Code).
    content_security_policy do |policy|
      policy.frame_ancestors :none
      policy.form_action nil
    end

    before_action :bind_resource, only: %i[new create]

    private
      # RFC 8707 section 2. The grant is bound to exactly one resource. Doorkeeper
      # builds its pre-authorization from `params`, so the canonical resource
      # written here is what `custom_access_token_attributes` stores.
      #
      # The scope is forced as well. There is one scope, and a client that asks
      # for `offline_access` or for nothing must still get a token /mcp accepts.
      #
      # A foreign resource is answered at the redirect URI only when the client
      # and that URI check out. Otherwise the action runs, and Doorkeeper renders
      # its own error for the unknown client or redirect URI.
      def bind_resource
        if (resource = AuthorizationServer.parse_resource(params[:resource]))
          params[:resource] = resource
          params[:scope] = Doorkeeper.config.default_scopes.to_s
        elsif pre_auth.client_valid?
          redirect_to invalid_target_redirect_uri, allow_other_host: true
        end
      end

      def invalid_target_redirect_uri
        uri = URI.parse(pre_auth.redirect_uri)
        answer = { error: "invalid_target", error_description: INVALID_TARGET_DESCRIPTION, state: pre_auth.state }
        uri.query = Rack::Utils.build_query(Rack::Utils.parse_query(uri.query).merge(answer.compact_blank))
        uri.to_s
      end
  end
end
