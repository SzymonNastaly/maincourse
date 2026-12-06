module McpServer
  # Accepts a Doorkeeper access token bound to the MCP resource whose user still
  # exists. Anything else raises InvalidTokenError, which the transport answers
  # with 401 and a challenge.
  class TokenVerifier < MCP::Server::OAuth::TokenVerifier
    Invalid = MCP::Server::OAuth::InvalidTokenError

    def verify(raw)
      token = Doorkeeper::AccessToken.by_token(raw)
      raise Invalid unless token&.accessible?
      # A nil resource fails too: a token minted by a path that skipped the binding is unusable here.
      raise Invalid, "The access token was not issued for this resource" unless token.resource == AuthorizationServer.mcp_resource
      raise Invalid unless User.exists?(token.resource_owner_id)

      # Refresh rotation: the refresh token this one replaced dies on its first use.
      token.revoke_previous_refresh_token!

      MCP::Server::OAuth::AccessToken.new(
        token: raw, client_id: token.application.uid, scopes: token.scopes.to_a, expires_at: token.expires_at.to_i,
        subject: token.resource_owner_id.to_s, issuer: AuthorizationServer.issuer,
        audience: token.resource, resource: token.resource
      )
    end
  end
end
