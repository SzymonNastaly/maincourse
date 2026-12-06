# Talks to /mcp the way Claude does once it holds an access token.
module McpTestHelper
  MCP_HEADERS = { "Content-Type" => "application/json", "Accept" => "application/json, text/event-stream" }.freeze

  def mcp_token_for(user, resource: AuthorizationServer.mcp_resource, client: create_oauth_client, **attributes)
    Doorkeeper::AccessToken.create!(
      application: client, resource_owner_id: user.id, scopes: "recipes", expires_in: 1.hour, resource:, **attributes
    ).plaintext_token
  end

  def mcp_request(token, method, params = nil, id: 1)
    body = { jsonrpc: "2.0", id:, method:, params: }.compact
    headers = MCP_HEADERS.merge("MCP-Protocol-Version" => "2025-06-18")
    headers["Authorization"] = "Bearer #{token}" if token
    post "/mcp", params: body.to_json, headers:
  end

  # Returns the tools/call result: content, isError and structuredContent.
  def call_tool(token, name, **arguments)
    mcp_request(token, "tools/call", { name:, arguments: })
    assert_response :success
    response.parsed_body.fetch("result")
  end
end

ActiveSupport.on_load(:action_dispatch_integration_test) do
  include McpTestHelper
end
