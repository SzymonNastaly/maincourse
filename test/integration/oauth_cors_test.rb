require "test_helper"

# Browser-based MCP clients such as MCP Inspector call these endpoints with fetch.
class OauthCorsTest < ActionDispatch::IntegrationTest
  ORIGIN = "http://localhost:6274"

  test "a preflight on the token endpoint succeeds" do
    preflight "/oauth/token", method: "POST"

    assert_response :success
    assert_equal "*", response.headers["Access-Control-Allow-Origin"]
    assert_equal "GET, POST, OPTIONS", response.headers["Access-Control-Allow-Methods"]
    assert_equal "content-type", response.headers["Access-Control-Allow-Headers"]
  end

  test "preflights succeed on every endpoint a browser client calls" do
    {
      "/oauth/register" => "POST",
      "/oauth/revoke" => "POST",
      "/.well-known/oauth-authorization-server" => "GET",
      "/.well-known/oauth-protected-resource/mcp" => "GET",
      "/mcp" => "POST"
    }.each do |path, method|
      preflight path, method:, request_headers: "authorization, content-type"

      assert_response :success, path
      assert_equal "*", response.headers["Access-Control-Allow-Origin"], path
      assert_equal "authorization, content-type", response.headers["Access-Control-Allow-Headers"], path
    end
  end

  test "responses let the page read the body and the WWW-Authenticate header" do
    get "/.well-known/oauth-protected-resource/mcp", headers: { "Origin" => ORIGIN }

    assert_response :success
    assert_equal "*", response.headers["Access-Control-Allow-Origin"]
    assert_equal "WWW-Authenticate", response.headers["Access-Control-Expose-Headers"]
  end

  test "the consent endpoint is closed to cross-origin requests" do
    preflight "/oauth/authorize", method: "POST"

    assert_nil response.headers["Access-Control-Allow-Origin"]
  end

  private
    def preflight(path, method:, request_headers: "content-type")
      options path, headers: {
        "Origin" => ORIGIN, "Access-Control-Request-Method" => method, "Access-Control-Request-Headers" => request_headers
      }
    end
end
