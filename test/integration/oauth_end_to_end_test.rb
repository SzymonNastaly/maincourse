require "test_helper"

# Connects the way Claude does, with nothing but the MCP URL to start from.
# The /mcp endpoint itself is not exercised here.
class OauthEndToEndTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    host! "app.getmaincourse.com"
    https!
  end

  test "discovery, registration, consent, token, refresh rotation and revocation" do
    get "/.well-known/oauth-protected-resource/mcp"
    resource_metadata = response.parsed_body
    assert_equal "https://app.getmaincourse.com/mcp", resource_metadata.fetch("resource")

    get "#{resource_metadata.fetch("authorization_servers").first}/.well-known/oauth-authorization-server"
    server = response.parsed_body
    assert_equal [ "S256" ], server.fetch("code_challenge_methods_supported")

    post server.fetch("registration_endpoint"), params: OauthFlowTestHelper::CLAUDE_REGISTRATION.dup,
      headers: { "Content-Type" => "application/json" }
    assert_response :created
    client_id = response.parsed_body.fetch("client_id")

    authorize_url = "#{server.fetch("authorization_endpoint")}?" + {
      response_type: "code", client_id:, redirect_uri: "https://claude.ai/api/mcp/auth_callback",
      code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(OauthFlowTestHelper::CODE_VERIFIER), padding: false),
      code_challenge_method: "S256", state: "claude-state", scope: server.fetch("scopes_supported").join(" "),
      resource: resource_metadata.fetch("resource")
    }.to_query
    get authorize_url
    assert_redirected_to "https://app.getmaincourse.com/session/new"

    post "/session", params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to authorize_url
    follow_redirect!
    assert_select "[data-testid=oauth-heading]", "Claude wants to access your MainCourse account"
    assert_select "[data-testid=oauth-redirect-host]", "claude.ai"

    allow_form = css_select("form").find { |form| form.at("[data-testid=oauth-allow]") }
    post allow_form["action"], params: allow_form.css("input[type=hidden]").to_h { |input| [ input["name"], input["value"] ] }
    callback = URI(response.location)
    assert_equal "https://claude.ai/api/mcp/auth_callback", "#{callback.scheme}://#{callback.host}#{callback.path}"
    assert_equal "claude-state", redirect_query.fetch("state")
    code = redirect_query.fetch("code")

    # Claude's server makes the remaining requests, without the browser's cookies.
    reset!
    host! "app.getmaincourse.com"
    https!
    token_endpoint = server.fetch("token_endpoint")
    post token_endpoint, params: {
      grant_type: "authorization_code", client_id:, code:, redirect_uri: "https://claude.ai/api/mcp/auth_callback",
      code_verifier: OauthFlowTestHelper::CODE_VERIFIER, resource: resource_metadata.fetch("resource")
    }
    assert_response :success
    first = response.parsed_body
    assert_equal [ "Bearer", "recipes" ], first.values_at("token_type", "scope")
    assert_equal "https://app.getmaincourse.com/mcp", Doorkeeper::AccessToken.by_token(first.fetch("access_token")).resource

    refresh = { grant_type: "refresh_token", client_id:, resource: resource_metadata.fetch("resource") }
    post token_endpoint, params: refresh.merge(refresh_token: first.fetch("refresh_token"))
    assert_response :success
    second = response.parsed_body
    assert_not_equal first.fetch("refresh_token"), second.fetch("refresh_token")

    # A client that lost that response can still refresh with the old token.
    post token_endpoint, params: refresh.merge(refresh_token: first.fetch("refresh_token"))
    assert_response :success

    # McpServer::TokenVerifier does this on every /mcp call.
    Doorkeeper::AccessToken.by_token(second.fetch("access_token")).revoke_previous_refresh_token!
    post token_endpoint, params: refresh.merge(refresh_token: first.fetch("refresh_token"))
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body.fetch("error")
    assert_not Doorkeeper::AccessToken.by_token(first.fetch("access_token")).accessible?
    assert Doorkeeper::AccessToken.by_token(second.fetch("access_token")).accessible?

    other_client = create_oauth_client(name: "Another client")
    post server.fetch("revocation_endpoint"), params: { token: second.fetch("refresh_token"), client_id: other_client.uid }
    assert_response :forbidden
    assert Doorkeeper::AccessToken.by_token(second.fetch("access_token")).accessible?

    post server.fetch("revocation_endpoint"), params: { token: second.fetch("refresh_token"), client_id: }
    assert_response :success
    assert_not Doorkeeper::AccessToken.by_token(second.fetch("access_token")).accessible?
    post token_endpoint, params: refresh.merge(refresh_token: second.fetch("refresh_token"))
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body.fetch("error")
  end

  test "an OAuth access token is not accepted by the app API" do
    client = create_oauth_client
    sign_in_as @user
    exchange_code client, approve_authorization(client)
    access_token = response.parsed_body.fetch("access_token")

    get "/api/v1/recipes", headers: { "Authorization" => "Bearer #{access_token}" }

    assert_response :unauthorized
    assert_equal "unauthorized", response.parsed_body["error_code"]
  end
end
