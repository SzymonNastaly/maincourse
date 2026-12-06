# The MCP server behind /mcp. See docs/mcp-server.md.
module McpServer
  VERSION = "1.0.0"

  # The single list of tools. test/services/mcp_server/tool_contract_test.rb
  # compares it with McpServer::Tools.constants.
  TOOLS = [
    Tools::SaveRecipe, Tools::ImportRecipeFromUrl, Tools::SearchRecipes,
    Tools::GetRecipe, Tools::UpdateRecipe, Tools::AddToShoppingList
  ].freeze

  def self.resource_metadata
    MCP::Server::OAuth::ProtectedResourceMetadata.new(
      resource: AuthorizationServer.mcp_resource,
      authorization_servers: [ AuthorizationServer.issuer ],
      scopes_supported: Doorkeeper.config.scopes.to_a,
      resource_name: "MainCourse"
    )
  end

  # Built per request: stateless, so nothing is shared between Puma workers.
  def self.transport
    server = MCP::Server.new(
      name: "maincourse", title: "MainCourse", version: VERSION, tools: TOOLS,
      instructions: "MainCourse is the user's recipe collection and shopping list."
    )
    MCP::Server::Transports::StreamableHTTPTransport.new(
      server,
      stateless: true, enable_json_response: true, serve_subscriptions_listen: false,
      # config.hosts already refuses foreign Host headers, and a bearer-only
      # endpoint has no ambient credential for a foreign Origin to ride on.
      dns_rebinding_protection: false,
      token_verifier: TokenVerifier.new, resource_metadata:,
      required_scopes: Doorkeeper.config.default_scopes.to_a
    )
  end
end
