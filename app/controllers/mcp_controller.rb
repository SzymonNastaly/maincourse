# The remote MCP endpoint (docs/mcp-server.md). The gem's transport checks the
# bearer token, speaks JSON-RPC and builds every response.
class McpController < ActionController::API
  def handle
    status, headers, body = McpServer.transport.handle_request(request)
    self.status = status
    self.headers.merge!(headers)
    self.response_body = body
  end
end
