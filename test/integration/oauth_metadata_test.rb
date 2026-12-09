require "test_helper"

class OauthMetadataTest < ActionDispatch::IntegrationTest
  test "the authorization server metadata advertises the canonical endpoints and what Doorkeeper is configured for" do
    get "/.well-known/oauth-authorization-server"

    assert_response :success
    assert_equal "application/json", response.media_type
    assert_equal(
      {
        "issuer" => "https://app.getmaincourse.com",
        "authorization_endpoint" => "https://app.getmaincourse.com/oauth/authorize",
        "token_endpoint" => "https://app.getmaincourse.com/oauth/token",
        "revocation_endpoint" => "https://app.getmaincourse.com/oauth/revoke",
        "registration_endpoint" => "https://app.getmaincourse.com/oauth/register",
        "response_types_supported" => [ "code" ],
        "grant_types_supported" => [ "authorization_code", "refresh_token" ],
        "code_challenge_methods_supported" => [ "S256" ],
        "token_endpoint_auth_methods_supported" => [ "none" ],
        "revocation_endpoint_auth_methods_supported" => [ "none" ],
        "scopes_supported" => [ "recipes" ],
        "service_documentation" => "https://app.getmaincourse.com/settings/edit"
      },
      response.parsed_body
    )
  end

  test "the protected resource metadata names the MCP resource and this authorization server at both paths" do
    %w[/.well-known/oauth-protected-resource /.well-known/oauth-protected-resource/mcp].each do |path|
      get path

      assert_response :success
      assert_equal(
        {
          "resource" => "https://app.getmaincourse.com/mcp",
          "authorization_servers" => [ "https://app.getmaincourse.com" ],
          "scopes_supported" => [ "recipes" ],
          "bearer_methods_supported" => [ "header" ],
          "resource_name" => "MainCourse"
        },
        response.parsed_body,
        path
      )
    end
  end

  test "a request on another accepted host still gets the canonical host" do
    host! "cook.hauptgang.app"

    get "/.well-known/oauth-authorization-server"
    assert_equal "https://app.getmaincourse.com/oauth/token", response.parsed_body["token_endpoint"]

    get "/.well-known/oauth-protected-resource/mcp"
    assert_equal "https://app.getmaincourse.com/mcp", response.parsed_body["resource"]
  end
end
