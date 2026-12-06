require "test_helper"
require "socket"
require "stringio"
require "zlib"

module RecipeImporters
  class SafeHttpClientTest < ActiveSupport::TestCase
    class StubResolver
      def initialize(mapping)
        @mapping = mapping
      end

      def getaddresses(host)
        Array(@mapping.fetch(host, []))
      end
    end

    test "fetches public URL and returns response with final_url" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/recipe")
        .to_return(status: 200, body: "<html>ok</html>", headers: { "Content-Type" => "text/html; charset=utf-8" })

      response = SafeHttpClient.get(
        "https://example.com/recipe",
        max_bytes: 1024,
        allowed_content_types: %w[text/html],
        resolver: resolver
      )

      assert response.success?
      assert_equal 200, response.status
      assert_equal "<html>ok</html>", response.body
      assert_equal "https://example.com/recipe", response.final_url
    end

    test "blocks private initial URL without sending a request" do
      resolver = StubResolver.new("evil.example" => [ "127.0.0.1" ])
      stub = stub_request(:get, "https://evil.example/secret").to_return(status: 200, body: "secret")

      assert_raises(SafeHttpClient::BlockedUrlError) do
        SafeHttpClient.get("https://evil.example/secret", max_bytes: 1024, resolver: resolver)
      end

      assert_not_requested stub
    end

    test "follows relative and absolute redirects and validates every hop" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/start")
        .to_return(status: 302, headers: { "Location" => "/final" })
      stub_request(:get, "https://example.com/final")
        .to_return(status: 200, body: "<html>done</html>", headers: { "Content-Type" => "text/html" })

      response = SafeHttpClient.get(
        "https://example.com/start",
        max_bytes: 1024,
        allowed_content_types: %w[text/html],
        resolver: resolver
      )

      assert_equal "<html>done</html>", response.body
      assert_equal "https://example.com/final", response.final_url
    end

    test "blocks redirect to private address" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ], "169.254.169.254" => [ "169.254.169.254" ])
      stub_request(:get, "https://example.com/start")
        .to_return(status: 302, headers: { "Location" => "http://169.254.169.254/latest/meta-data/" })
      internal = stub_request(:get, "http://169.254.169.254/latest/meta-data/")
        .to_return(status: 200, body: "secret")

      assert_raises(SafeHttpClient::BlockedUrlError) do
        SafeHttpClient.get("https://example.com/start", max_bytes: 1024, resolver: resolver)
      end

      assert_not_requested internal
    end

    test "raises TooManyRedirectsError when redirect limit is exceeded" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/r1").to_return(status: 302, headers: { "Location" => "https://example.com/r2" })
      stub_request(:get, "https://example.com/r2").to_return(status: 302, headers: { "Location" => "https://example.com/r3" })

      assert_raises(SafeHttpClient::TooManyRedirectsError) do
        SafeHttpClient.get("https://example.com/r1", max_bytes: 1024, max_redirects: 1, resolver: resolver)
      end
    end

    test "rejects disallowed content type on 2xx response" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/file")
        .to_return(status: 200, body: "<svg/>", headers: { "Content-Type" => "image/svg+xml" })

      assert_raises(SafeHttpClient::InvalidContentTypeError) do
        SafeHttpClient.get(
          "https://example.com/file",
          max_bytes: 1024,
          allowed_content_types: %w[image/jpeg image/png],
          resolver: resolver
        )
      end
    end

    test "does not raise InvalidContentTypeError on 404 responses" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/missing")
        .to_return(status: 404, body: "Not Found", headers: { "Content-Type" => "text/plain" })

      response = SafeHttpClient.get(
        "https://example.com/missing",
        max_bytes: 1024,
        allowed_content_types: %w[text/html],
        resolver: resolver
      )

      assert_not response.success?
      assert_equal 404, response.status
    end

    test "aborts early when Content-Length exceeds max_bytes" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/huge")
        .to_return(status: 200, body: "x", headers: { "Content-Type" => "text/html", "Content-Length" => "50000" })

      assert_raises(SafeHttpClient::ResponseTooLargeError) do
        SafeHttpClient.get("https://example.com/huge", max_bytes: 1024, resolver: resolver)
      end
    end

    test "aborts when decoded response body exceeds max_bytes" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/large")
        .to_return(status: 200, body: "a" * 2048, headers: { "Content-Type" => "text/html" })

      assert_raises(SafeHttpClient::ResponseTooLargeError) do
        SafeHttpClient.get("https://example.com/large", max_bytes: 1024, resolver: resolver)
      end
    end

    test "aborts gzip bomb when inflated bytes exceed max_bytes and pins ipaddr on Net::HTTP" do
      gz_io = StringIO.new
      Zlib::GzipWriter.wrap(gz_io) { |gz| gz.write("A" * 50_000) }
      compressed = gz_io.string

      server = TCPServer.new("127.0.0.1", 0)
      port = server.addr[1]
      received_host = nil

      thread = Thread.new do
        sock = server.accept
        begin
          while (line = sock.gets) && line != "\r\n"
            received_host = line.strip if line.start_with?("Host:")
          end
          sock.write("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Encoding: gzip\r\nContent-Length: #{compressed.bytesize}\r\n\r\n")
          sock.write(compressed)
        rescue Errno::EPIPE, Errno::ECONNRESET, IOError
          # Expected when client aborts early on ResponseTooLargeError
        ensure
          sock.close
        end
      end

      validation_result = UrlValidator::Result.new(success?: true, error: nil, resolved_ip: "127.0.0.1")
      fake_validator = Struct.new(:result) { def validate = result }.new(validation_result)

      WebMock.allow_net_connect!
      begin
        UrlValidator.stub(:new, ->(*_args, **_kwargs) { fake_validator }) do
          assert_raises(SafeHttpClient::ResponseTooLargeError) do
            SafeHttpClient.get("http://rebind.invalid:#{port}/bomb", max_bytes: 1024)
          end
        end
      ensure
        WebMock.disable_net_connect!(allow_localhost: true)
        thread.join(2)
        server.close
      end

      assert_equal "Host: rebind.invalid:#{port}", received_host
    end

    test "raises TimeoutError when total wall-clock budget is exceeded" do
      resolver = StubResolver.new("example.com" => [ "93.184.216.34" ])
      stub_request(:get, "https://example.com/slow")
        .to_return(status: 200, body: "hello", headers: { "Content-Type" => "text/html" })

      client = SafeHttpClient.new(max_bytes: 1024, total_timeout: 5, resolver: resolver)
      ticks = [ 0.0, 0.1, 6.0 ]
      client.stub(:monotonic_now, -> { ticks.shift || 6.0 }) do
        assert_raises(SafeHttpClient::TimeoutError) do
          client.get("https://example.com/slow")
        end
      end
    end
  end
end
