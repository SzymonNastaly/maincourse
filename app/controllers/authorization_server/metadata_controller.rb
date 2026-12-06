module AuthorizationServer
  # The two documents a client discovers this server from. Every value derives
  # from AuthorizationServer, McpServer, Doorkeeper.config or a route helper.
  class MetadataController < ActionController::API
    # RFC 9728: GET /.well-known/oauth-protected-resource(/mcp)
    def protected_resource
      render json: McpServer.resource_metadata.to_h
    end

    # RFC 8414: GET /.well-known/oauth-authorization-server
    def authorization_server
      render json: {
        issuer: AuthorizationServer.issuer,
        authorization_endpoint: oauth_authorization_url,
        token_endpoint: oauth_token_url,
        revocation_endpoint: oauth_revoke_url,
        registration_endpoint: oauth_register_url,
        response_types_supported: Doorkeeper.config.authorization_response_types,
        grant_types_supported: Doorkeeper.config.token_grant_types,
        code_challenge_methods_supported: Doorkeeper.config.pkce_code_challenge_methods_supported,
        token_endpoint_auth_methods_supported: [ "none" ],
        revocation_endpoint_auth_methods_supported: [ "none" ],
        scopes_supported: Doorkeeper.config.scopes.to_a,
        service_documentation: edit_settings_url
      }
    end

    private
      def default_url_options = AuthorizationServer.url_options
  end
end
