# The gem reports a failed request with its raw JSON-RPC body as context. That
# body holds the user's recipes, so it stays out of the error tracker.
MCP.configure do |config|
  config.exception_reporter = lambda do |error, context|
    Rails.error.report(error, handled: true, source: "mcp", context: context.except(:request))
  end
end
