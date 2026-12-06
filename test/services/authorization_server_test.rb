require "test_helper"

class AuthorizationServerTest < ActiveSupport::TestCase
  test "the issuer and the MCP resource come from the canonical host" do
    assert_equal "https://app.getmaincourse.com", AuthorizationServer.issuer
    assert_equal "https://app.getmaincourse.com/mcp", AuthorizationServer.mcp_resource
  end

  test "a local server without a tunnel is plain http" do
    with_canonical_host("localhost:3000") do
      assert_equal "http://localhost:3000", AuthorizationServer.issuer
      assert_equal "http://localhost:3000/mcp", AuthorizationServer.parse_resource("http://localhost:3000/mcp")
    end
  end

  test "parse_resource accepts an absent resource and spellings of the MCP resource" do
    [ nil, "", "https://app.getmaincourse.com/mcp", "https://app.getmaincourse.com/mcp/",
      "https://APP.GetMainCourse.com/mcp", "HTTPS://app.getmaincourse.com:443/mcp" ].each do |param|
      assert_equal "https://app.getmaincourse.com/mcp", AuthorizationServer.parse_resource(param), param.inspect
    end
  end

  test "parse_resource refuses every other resource" do
    [ "https://app.getmaincourse.com", "https://app.getmaincourse.com/", "https://app.getmaincourse.com/api/v1",
      "https://app.getmaincourse.com/MCP", "https://app.getmaincourse.com/mcp/extra",
      "https://app.getmaincourse.com/mcp?x=1", "https://app.getmaincourse.com/mcp#frag",
      "http://app.getmaincourse.com/mcp", "https://app.getmaincourse.com:8443/mcp",
      "https://user@app.getmaincourse.com/mcp", "https://evil.example/mcp", "https://app.getmaincourse.com.evil.example/mcp",
      "/mcp", "not a uri", [ "https://app.getmaincourse.com/mcp" ],
      { "0" => "https://app.getmaincourse.com/mcp" } ].each do |param|
      assert_nil AuthorizationServer.parse_resource(param), param.inspect
    end
  end

  private
    def with_canonical_host(host)
      config = Rails.application.config.x
      original = config.canonical_host
      config.canonical_host = host
      yield
    ensure
      config.canonical_host = original
    end
end
