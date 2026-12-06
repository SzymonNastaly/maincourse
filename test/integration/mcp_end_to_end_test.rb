require "test_helper"

# Connects the way Claude does, from nothing but the MCP URL, then uses the
# tools, refreshes, and is disconnected in Settings.
class McpEndToEndTest < ActionDispatch::IntegrationTest
  MCP_URL = "https://app.getmaincourse.com/mcp"

  setup do
    @user = users(:one)
    host! "app.getmaincourse.com"
    https!
  end

  test "discovery, registration, consent, tools, refresh and disconnect" do
    post MCP_URL, params: { jsonrpc: "2.0", id: 1, method: "initialize", params: {} }.to_json, headers: MCP_HEADERS
    assert_response :unauthorized
    resource_metadata_url = response.headers["WWW-Authenticate"][/resource_metadata="([^"]+)"/, 1]

    get resource_metadata_url
    resource = response.parsed_body.fetch("resource")
    get "#{response.parsed_body.fetch("authorization_servers").first}/.well-known/oauth-authorization-server"
    server = response.parsed_body

    post server.fetch("registration_endpoint"), params: OauthFlowTestHelper::CLAUDE_REGISTRATION.dup,
      headers: { "Content-Type" => "application/json" }
    client_id = response.parsed_body.fetch("client_id")

    authorize_url = "#{server.fetch("authorization_endpoint")}?" + {
      response_type: "code", client_id:, redirect_uri: OauthFlowTestHelper::CLAUDE_REDIRECT_URI,
      code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(OauthFlowTestHelper::CODE_VERIFIER), padding: false),
      code_challenge_method: "S256", state: "claude-state", resource:
    }.to_query
    get authorize_url
    post "/session", params: { email_address: @user.email_address, password: "password" }
    follow_redirect!
    allow_form = css_select("form").find { |form| form.at("[data-testid=oauth-allow]") }
    post allow_form["action"], params: allow_form.css("input[type=hidden]").to_h { |input| [ input["name"], input["value"] ] }
    code = redirect_query.fetch("code")

    reset!
    host! "app.getmaincourse.com"
    https!
    token_endpoint = server.fetch("token_endpoint")
    post token_endpoint, params: {
      grant_type: "authorization_code", client_id:, code:, redirect_uri: OauthFlowTestHelper::CLAUDE_REDIRECT_URI,
      code_verifier: OauthFlowTestHelper::CODE_VERIFIER, resource:
    }
    first = response.parsed_body

    mcp_request(first.fetch("access_token"), "tools/list")
    assert_equal %w[save_recipe import_recipe_from_url search_recipes get_recipe update_recipe add_to_shopping_list],
      response.parsed_body.dig("result", "tools").pluck("name")

    saved = call_tool(first.fetch("access_token"), "save_recipe",
      name: "Lemon risotto", ingredients: [ "200 g arborio rice", "1 lemon" ], instructions: [ "Toast the rice.", "Add stock." ])
    recipe_id = saved.dig("structuredContent", "recipe", "id")
    assert_equal [ @user.personal_cookbook.id, @user.id ], Recipe.find(recipe_id).values_at(:cookbook_id, :user_id)

    refresh = { grant_type: "refresh_token", client_id:, resource: }
    post token_endpoint, params: refresh.merge(refresh_token: first.fetch("refresh_token"))
    second = response.parsed_body
    got = call_tool(second.fetch("access_token"), "get_recipe", recipe_id:)
    assert_equal [ "200 g arborio rice", "1 lemon" ], got.dig("structuredContent", "recipe", "ingredients")
    post token_endpoint, params: refresh.merge(refresh_token: first.fetch("refresh_token"))
    assert_equal "invalid_grant", response.parsed_body.fetch("error")

    post "/session", params: { email_address: @user.email_address, password: "password" }
    get "/settings/edit"
    assert_select "[data-testid=connected-app] span", text: "Claude"
    delete css_select("[data-testid=connected-app] form").first["action"]
    assert_redirected_to "https://app.getmaincourse.com/settings/edit"

    mcp_request(second.fetch("access_token"), "tools/list")
    assert_response :unauthorized
    assert_match(/\ABearer error="invalid_token"/, response.headers["WWW-Authenticate"])
    post token_endpoint, params: refresh.merge(refresh_token: second.fetch("refresh_token"))
    assert_equal "invalid_grant", response.parsed_body.fetch("error")
  end
end
