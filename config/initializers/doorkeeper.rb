# OAuth 2.1 authorization server for the MCP connector.
# See docs/oauth-authorization-server.md.
Doorkeeper.configure do
  orm :active_record

  # Consent runs inside the web app, so the cookie session, WebLocale, CSRF
  # protection and the remembered return URL all come from ApplicationController.
  base_controller "ApplicationController"

  # Authentication#require_authentication has already sent guests to sign-in.
  resource_owner_authenticator { Current.user }

  grant_flows %w[authorization_code]
  use_refresh_token
  force_pkce
  pkce_code_challenge_methods %w[S256]

  # Access tokens, refresh tokens and authorization codes are stored as SHA-256.
  hash_token_secrets

  default_scopes :recipes
  access_token_expires_in 1.hour
  authorization_code_expires_in 5.minutes

  # RFC 8707. Doorkeeper copies `resource` from the authorize request to the
  # grant, to the token and to every refreshed token.
  # AuthorizationServer::AuthorizationsController#bind_resource decides its value.
  custom_access_token_attributes [ :resource ]

  allow_token_introspection false
  access_token_methods :from_bearer_authorization

  # Claude Code listens on a loopback port over plain http (RFC 8252).
  force_ssl_in_redirect_uri { |uri| !AuthorizationServer::ClientRegistration.loopback?(uri) }

  # Errors go back to the client's redirect URI. Doorkeeper still renders,
  # and never redirects, when the client or the redirect URI itself is invalid.
  handle_auth_errors :redirect
end
