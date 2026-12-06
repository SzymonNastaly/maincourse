module AuthorizationServer
  class TokensController < Doorkeeper::TokensController
    before_action :check_resource, only: :create

    private
      # RFC 8707 section 2.2. A `resource` on the token request must match the
      # grant. Every grant is bound to the one MCP resource, so "parses to that
      # resource" is the same check and needs no grant lookup.
      def check_resource
        return if AuthorizationServer.parse_resource(params[:resource])

        render json: { error: "invalid_target", error_description: INVALID_TARGET_DESCRIPTION }, status: :bad_request
      end
  end
end
