# Drives the authorization server the way an OAuth client and a browser do.
module OauthFlowTestHelper
  CLAUDE_REDIRECT_URI = "https://claude.ai/api/mcp/auth_callback"
  CODE_VERIFIER = "a-code-verifier-that-is-at-least-forty-three-characters-long"
  # The body Claude sends to the registration endpoint.
  CLAUDE_REGISTRATION = '{"client_name":"Claude","redirect_uris":["https://claude.ai/api/mcp/auth_callback"],' \
    '"grant_types":["authorization_code","refresh_token"],"response_types":["code"],' \
    '"token_endpoint_auth_method":"none"}'

  def create_oauth_client(name: "Claude", redirect_uri: CLAUDE_REDIRECT_URI)
    Doorkeeper::Application.create!(name:, redirect_uri:, confidential: false)
  end

  def authorize_params(client, state: "state-123", **extra)
    {
      client_id: client.uid,
      redirect_uri: client.redirect_uri,
      response_type: "code",
      state:,
      code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(CODE_VERIFIER), padding: false),
      code_challenge_method: "S256",
      **extra
    }
  end

  # Presses Allow on the consent screen and returns the authorization code.
  def approve_authorization(client, **extra)
    post oauth_authorization_path, params: authorize_params(client, **extra)
    redirect_query.fetch("code")
  end

  def exchange_code(client, code, code_verifier: CODE_VERIFIER, **extra)
    post oauth_token_path, params: {
      grant_type: "authorization_code", client_id: client.uid, redirect_uri: client.redirect_uri,
      code:, code_verifier:, **extra
    }
  end

  def refresh_tokens(client, refresh_token, **extra)
    post oauth_token_path, params: { grant_type: "refresh_token", client_id: client.uid, refresh_token:, **extra }
  end

  def redirect_query
    Rack::Utils.parse_query(URI(response.location).query)
  end
end

ActiveSupport.on_load(:action_dispatch_integration_test) do
  include OauthFlowTestHelper
end
