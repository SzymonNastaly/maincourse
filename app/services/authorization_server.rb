# The one place that knows this server's public identity: the RFC 8414 issuer
# and the RFC 8707 resource that every token is bound to.
module AuthorizationServer
  INVALID_TARGET_DESCRIPTION = "The requested resource is not served by this authorization server."

  # No trailing slash. Plain http only for a local server without a tunnel.
  def self.issuer
    host = Rails.configuration.x.canonical_host
    "#{host.start_with?("localhost") ? "http" : "https"}://#{host}"
  end

  def self.mcp_resource
    "#{issuer}/mcp"
  end

  # For route helpers, so links point at the canonical host whichever host the
  # request arrived on.
  def self.url_options
    uri = URI.parse(issuer)
    { protocol: uri.scheme, host: uri.host, port: uri.port }
  end

  # Returns the canonical resource for a `resource` request parameter, or nil
  # when it names something else. A blank parameter means the only resource
  # there is. Host case and a trailing slash are forgiven. A repeated parameter
  # is refused, because one token carries one audience.
  def self.parse_resource(param)
    return unless param.nil? || param.is_a?(String)
    return mcp_resource if param.blank?

    uri = URI.parse(param).normalize
    uri.path = uri.path.chomp("/")
    mcp_resource if uri.to_s == mcp_resource
  rescue URI::InvalidURIError
    nil
  end
end
