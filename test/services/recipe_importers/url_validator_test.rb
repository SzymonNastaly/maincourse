require "test_helper"

module RecipeImporters
  class UrlValidatorTest < ActiveSupport::TestCase
    test "accepts valid http and https URLs" do
      %w[http://example.com/recipe https://example.com/recipe].each do |url|
        result = validate_url(url, resolve_to: "93.184.216.34")

        assert result.success?, "Expected #{url} to be valid"
        assert_nil result.error
        assert_equal "93.184.216.34", result.resolved_ip
      end
    end

    test "rejects blank, malformed, disallowed-scheme, blank-host, and userinfo URLs" do
      invalid_cases = [
        [ "", /cannot be blank/i ],
        [ nil, /cannot be blank/i ],
        [ "not a valid url at all", // ],
        [ "file:///etc/passwd", /only http and https/i ],
        [ "ftp://example.com/file", /only http and https/i ],
        [ "javascript:alert(1)", /only http and https/i ],
        [ "data:text/html,<h1>test</h1>", // ],
        [ "http:///path", /valid host/i ],
        [ "http://user@example.com/page", /username or password/i ],
        [ "http://user:pass@example.com/page", /username or password/i ]
      ]

      invalid_cases.each do |url, pattern|
        result = UrlValidator.new(url).validate

        assert_not result.success?, "Expected #{url.inspect} to be rejected"
        assert_match pattern, result.error
      end
    end

    test "rejects blocked ports" do
      [ 22, 25, 8080, 8443, 9999 ].each do |port|
        result = validate_url("https://example.com:#{port}/recipe", resolve_to: "93.184.216.34")

        assert_not result.success?, "Expected port #{port} to be rejected"
        assert_match(/port #{port} is not allowed/i, result.error)
      end
    end

    test "rejects blocked hostnames regardless of case or trailing dot" do
      %w[
        http://localhost/admin
        http://LOCALHOST/admin
        http://server.local/admin
        http://api.internal/admin
        http://app.localhost/admin
        http://localhost./admin
        http://app.localhost./admin
        http://server.local./admin
        http://api.internal./admin
      ].each do |url|
        result = UrlValidator.new(url).validate

        assert_not result.success?, "Expected #{url} to be rejected"
        assert_match(/hostname is not allowed/i, result.error)
      end
    end

    test "rejects private, loopback, link-local, CGNAT, IPv6, and reserved IP ranges" do
      blocked_ips = %w[
        127.0.0.1
        127.0.0.2
        ::1
        10.0.0.1
        172.16.0.1
        172.31.255.255
        192.168.1.1
        169.254.169.254
        0.0.0.0
        0.1.2.3
        100.64.0.1
        fd00:ec2::254
        ::ffff:169.254.169.254
        192.0.0.1
        198.18.0.1
        224.0.0.1
        240.0.0.1
        ::
        fec0::1
        ff02::1
        64:ff9b::127.0.0.1
        64:ff9b:1::1
        2002:7f00:1::
        2001::1
        100::1
      ]

      blocked_ips.each do |ip|
        result = validate_url("https://example.com/", resolve_to: ip)

        assert_not result.success?, "Expected #{ip} to be rejected"
        assert_match(/private or internal/i, result.error)
      end
    end

    test "validates DNS resolution results" do
      [
        [ "http://evil.example.com/", "192.168.1.1", /private or internal/i ],
        [ "https://example.com/", [ "93.184.216.34", "10.0.0.1" ], /private or internal/i ],
        [ "http://nonexistent.example.com/", nil, /could not resolve/i ]
      ].each do |url, ips, pattern|
        result = validate_url(url, resolve_to: ips)

        assert_not result.success?, "Expected #{url} resolving to #{ips.inspect} to fail"
        assert_match pattern, result.error
      end
    end

    test "sanitize_for_log strips query, fragment, and userinfo" do
      sanitized = UrlValidator.sanitize_for_log("https://user:secret@example.com/recipe?token=abc#section")

      assert_equal "https://example.com/recipe", sanitized
    end

    private

    def validate_url(url, resolve_to:)
      UrlValidator.new(url, resolver: StubResolver.new(resolve_to)).validate
    end

    class StubResolver
      def initialize(ips)
        @ips = Array(ips)
      end

      def getaddresses(_host)
        @ips
      end
    end
  end
end
