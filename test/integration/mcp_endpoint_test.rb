require "test_helper"

class McpEndpointTest < ActionDispatch::IntegrationTest
  CHALLENGE = 'Bearer scope="recipes", ' \
    'resource_metadata="https://app.getmaincourse.com/.well-known/oauth-protected-resource/mcp"'

  setup do
    @user = users(:one)
  end

  test "a request without a token is challenged to discover the authorization server" do
    mcp_request(nil, "initialize", initialize_params)

    assert_response :unauthorized
    assert_equal CHALLENGE, response.headers["WWW-Authenticate"]
  end

  test "an expired, revoked, foreign or unbound token is refused" do
    {
      "expired" => mcp_token_for(@user, created_at: 2.hours.ago),
      "revoked" => mcp_token_for(@user, revoked_at: 1.minute.ago),
      "foreign resource" => mcp_token_for(@user, resource: "https://other.example/mcp"),
      "no resource" => mcp_token_for(@user, resource: nil)
    }.each do |label, token|
      mcp_request(token, "tools/list")

      assert_response :unauthorized, label
      assert_match(/\ABearer error="invalid_token"/, response.headers["WWW-Authenticate"], label)
    end
  end

  test "a deleted user's token is refused" do
    token = mcp_token_for(@user)
    @user.destroy!

    mcp_request(token, "tools/list")

    assert_response :unauthorized
  end

  test "an app API token is refused" do
    mcp_request("test_token_active", "tools/list")

    assert_response :unauthorized
    assert_match(/\ABearer error="invalid_token"/, response.headers["WWW-Authenticate"])
  end

  test "initialize and tools/list answer over JSON-RPC" do
    token = mcp_token_for(@user)

    mcp_request(token, "initialize", initialize_params)
    assert_response :success
    result = response.parsed_body.fetch("result")
    assert_equal "2025-06-18", result.fetch("protocolVersion")
    assert_equal({ "name" => "maincourse", "title" => "MainCourse", "version" => "1.0.0" }, result.fetch("serverInfo"))
    assert_nil response.headers["Mcp-Session-Id"]

    mcp_request(token, "tools/list", id: 2)
    assert_response :success
    assert_equal({ "jsonrpc" => "2.0", "id" => 2, "result" => { "tools" => McpServer::TOOLS.map { |tool| tool.to_h.deep_stringify_keys } } },
      response.parsed_body)
  end

  test "GET is not allowed, because no stream is served" do
    get "/mcp", headers: { "Authorization" => "Bearer #{mcp_token_for(@user)}", "Accept" => "text/event-stream" }

    assert_response :method_not_allowed
  end

  test "the refresh token a new access token replaced dies when that access token is first used" do
    client = create_oauth_client
    sign_in_as @user
    exchange_code client, approve_authorization(client)
    first = response.parsed_body
    refresh_tokens client, first.fetch("refresh_token")
    second = response.parsed_body

    mcp_request(second.fetch("access_token"), "tools/list")
    assert_response :success

    refresh_tokens client, first.fetch("refresh_token")
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body.fetch("error")
  end

  private
    def initialize_params
      { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "test", version: "1" } }
    end
end
