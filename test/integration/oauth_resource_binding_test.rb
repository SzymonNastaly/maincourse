require "test_helper"

class OauthResourceBindingTest < ActionDispatch::IntegrationTest
  MCP_RESOURCE = "https://app.getmaincourse.com/mcp"

  setup do
    @user = users(:one)
    @client = create_oauth_client
    sign_in_as @user
  end

  test "an absent resource is bound to the MCP resource on the code and on the token" do
    get oauth_authorization_path, params: authorize_params(@client)
    assert_select "input[name=resource][value=?]", MCP_RESOURCE, count: 2

    code = approve_authorization(@client)
    assert_equal MCP_RESOURCE, Doorkeeper::AccessGrant.sole.resource

    exchange_code @client, code
    assert_response :success
    assert_equal MCP_RESOURCE, Doorkeeper::AccessToken.sole.resource
  end

  test "another spelling of the MCP resource is stored in its canonical form" do
    code = approve_authorization(@client, resource: "https://APP.getmaincourse.com/mcp/")
    exchange_code @client, code, resource: "https://APP.getmaincourse.com/mcp/"

    assert_response :success
    assert_equal MCP_RESOURCE, Doorkeeper::AccessToken.sole.resource
  end

  test "a foreign resource on the authorize request is sent back with invalid_target" do
    get oauth_authorization_path, params: authorize_params(@client, resource: "https://evil.example/mcp")

    callback = URI(response.location)
    assert_equal "https://claude.ai/api/mcp/auth_callback", "#{callback.scheme}://#{callback.host}#{callback.path}"
    assert_equal(
      { "error" => "invalid_target",
        "error_description" => "The requested resource is not served by this authorization server.",
        "state" => "state-123" },
      redirect_query
    )
  end

  test "a foreign or repeated resource on the consent form issues no code" do
    [ "https://evil.example/mcp", [ MCP_RESOURCE, "https://evil.example/mcp" ] ].each do |resource|
      assert_no_difference "Doorkeeper::AccessGrant.count" do
        post oauth_authorization_path, params: authorize_params(@client, resource:)
      end

      assert_equal "claude.ai", URI(response.location).host
      assert_equal "invalid_target", redirect_query["error"]
    end
  end

  test "a foreign resource is not answered at an unregistered redirect URI" do
    get oauth_authorization_path,
      params: authorize_params(@client, resource: "https://evil.example/mcp", redirect_uri: "https://evil.example/callback")

    assert_response :bad_request
    assert_nil response.location
    assert_select "[data-testid=oauth-error]"
  end

  test "a foreign resource on the code exchange gets invalid_target and no token" do
    code = approve_authorization(@client)

    exchange_code @client, code, resource: "https://evil.example/mcp"

    assert_response :bad_request
    assert_equal(
      { "error" => "invalid_target",
        "error_description" => "The requested resource is not served by this authorization server." },
      response.parsed_body
    )
    assert_equal 0, Doorkeeper::AccessToken.count
  end

  test "a refreshed token keeps the resource, and a foreign resource on the refresh gets invalid_target" do
    exchange_code @client, approve_authorization(@client, resource: MCP_RESOURCE), resource: MCP_RESOURCE
    refresh_token = response.parsed_body.fetch("refresh_token")

    refresh_tokens @client, refresh_token, resource: "https://evil.example/mcp"
    assert_response :bad_request
    assert_equal "invalid_target", response.parsed_body["error"]

    refresh_tokens @client, refresh_token, resource: MCP_RESOURCE
    assert_response :success
    refreshed = Doorkeeper::AccessToken.by_token(response.parsed_body.fetch("access_token"))
    assert_equal MCP_RESOURCE, refreshed.resource
    assert_equal "recipes", refreshed.scopes.to_s
    assert_equal 2, Doorkeeper::AccessToken.count
  end

  test "a client that asks for offline_access or for no scope gets a recipes token with a refresh token" do
    [ { scope: "offline_access" }, { scope: "recipes offline_access" }, {} ].each do |requested|
      get oauth_authorization_path, params: authorize_params(@client, **requested)
      assert_select "input[name=scope][value=recipes]", 2

      exchange_code @client, approve_authorization(@client, **requested)

      assert_response :success
      assert_equal "recipes", response.parsed_body["scope"]
      assert response.parsed_body["refresh_token"].present?
    end
  end
end
