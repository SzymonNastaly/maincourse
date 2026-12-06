require "test_helper"

class OauthClientRegistrationTest < ActionDispatch::IntegrationTest
  CLAUDE_BODY = '{"client_name":"Claude","redirect_uris":["https://claude.ai/api/mcp/auth_callback"],' \
    '"grant_types":["authorization_code","refresh_token"],"response_types":["code"],' \
    '"token_endpoint_auth_method":"none"}'

  test "Claude's registration creates a public client and echoes RFC 7591 metadata" do
    freeze_time

    assert_difference "Doorkeeper::Application.count", 1 do
      register_raw CLAUDE_BODY
    end

    assert_response :created
    assert_equal "no-store", response.headers["Cache-Control"]
    application = Doorkeeper::Application.sole
    assert_equal(
      {
        "client_id" => application.uid,
        "client_id_issued_at" => Time.current.to_i,
        "client_name" => "Claude",
        "redirect_uris" => [ "https://claude.ai/api/mcp/auth_callback" ],
        "grant_types" => [ "authorization_code", "refresh_token" ],
        "response_types" => [ "code" ],
        "token_endpoint_auth_method" => "none",
        "scope" => "recipes"
      },
      response.parsed_body
    )
    assert_equal [ false, nil, "https://claude.ai/api/mcp/auth_callback" ],
      [ application.confidential, application.secret, application.redirect_uri ]
  end

  test "what a client asks for beyond its name and redirect URIs is replaced, and no secret is issued" do
    register(
      client_name: "Confidential", redirect_uris: [ "https://client.example/cb" ],
      token_endpoint_auth_method: "client_secret_post", grant_types: [ "client_credentials" ],
      response_types: [ "token" ], scope: "admin", client_uri: "https://client.example", jwks: { keys: [] }
    )

    assert_response :created
    body = response.parsed_body
    assert_equal [ "none", [ "authorization_code", "refresh_token" ], [ "code" ], "recipes" ],
      body.values_at("token_endpoint_auth_method", "grant_types", "response_types", "scope")
    assert_equal %w[client_id client_id_issued_at client_name grant_types redirect_uris response_types scope
                    token_endpoint_auth_method], body.keys.sort
    assert_nil Doorkeeper::Application.sole.secret
  end

  test "a client that sends JSON without the JSON content type still registers" do
    register_raw CLAUDE_BODY, content_type: "text/plain"

    assert_response :created
    assert_equal "Claude", response.parsed_body["client_name"]
  end

  test "loopback http redirect URIs register, and the client can then authorize" do
    register(client_name: "Claude Code",
      redirect_uris: [ "http://localhost:53682/callback", "http://127.0.0.1:1234/cb", "http://[::1]:8080/cb" ])
    assert_response :created
    client = Doorkeeper::Application.sole

    sign_in_as users(:one)
    post oauth_authorization_path, params: authorize_params(client, redirect_uri: "http://localhost:53682/callback")

    assert response.location.start_with?("http://localhost:53682/callback?code="), response.location
  end

  test "the client name is cleaned for the consent screen and falls back to the redirect host" do
    {
      "  Claude\u0000\n‮evil  " => "Claude evil",
      "x" * 200 => "x" * 80,
      "" => "claude.ai",
      nil => "claude.ai",
      [ "Claude" ] => "claude.ai"
    }.each do |given, stored|
      register(client_name: given, redirect_uris: [ "https://claude.ai/api/mcp/auth_callback" ])

      assert_response :created
      assert_equal stored, response.parsed_body["client_name"], given.inspect
    end
  end

  test "redirect URIs that are not https or loopback http are refused" do
    long_uri = "https://claude.ai/#{"a" * 2000}"
    [
      nil, [], "https://claude.ai/cb", [ 123 ], [ nil ],
      Array.new(6) { |index| "https://claude.ai/cb#{index}" },
      [ "http://claude.ai/cb" ], [ "http://localhost.evil.example/cb" ], [ "http://192.168.1.10/cb" ],
      [ "https://claude.ai/cb#fragment" ], [ "https://user:secret@claude.ai/cb" ],
      [ "cursor://callback" ], [ "javascript:alert(1)" ], [ "urn:ietf:wg:oauth:2.0:oob" ],
      [ "/callback" ], [ "https:///callback" ], [ "claude.ai/cb" ],
      [ "https://claude.ai/cb https://evil.example/cb" ], [ "https://claude.ai/cb\nhttps://evil.example/cb" ],
      [ "https://claude.ai/cb\n" ], [ long_uri ],
      [ "https://claude.ai/cb", "http://evil.example/cb" ]
    ].each do |redirect_uris|
      assert_no_difference "Doorkeeper::Application.count", redirect_uris.inspect.first(80) do
        register(client_name: "Claude", redirect_uris:)
      end

      assert_response :bad_request, redirect_uris.inspect.first(80)
      assert_equal "invalid_redirect_uri", response.parsed_body["error"], redirect_uris.inspect.first(80)
    end
  end

  test "the refusal names the offending redirect URI" do
    register(client_name: "Claude", redirect_uris: [ "https://claude.ai/cb", "http://evil.example/cb" ])

    assert_equal(
      { "error" => "invalid_redirect_uri",
        "error_description" => "Not an allowed redirect URI: http://evil.example/cb. " \
          "Use https, or http with a loopback host, without a fragment or user info." },
      response.parsed_body
    )
  end

  test "five redirect URIs are accepted" do
    register(client_name: "Claude", redirect_uris: Array.new(5) { |index| "https://claude.ai/cb#{index}" })

    assert_response :created
    assert_equal 5, Doorkeeper::Application.sole.redirect_uri.split.size
  end

  test "a body that is not a JSON object is refused" do
    [ "[1, 2]", '"Claude"', "null", "{not json", "client_name=Claude", "" ].each do |body|
      %w[application/json text/plain].each do |content_type|
        assert_no_difference "Doorkeeper::Application.count" do
          register_raw body, content_type:
        end

        assert_response :bad_request, body
        assert_equal(
          { "error" => "invalid_client_metadata", "error_description" => "The request body must be a JSON object." },
          response.parsed_body,
          body
        )
      end
    end
  end

  test "a body over 16 KB is refused" do
    body = { client_name: "Claude", redirect_uris: [ "https://claude.ai/cb" ], padding: "x" * 16.kilobytes }.to_json

    register_raw body

    assert_response :bad_request
    assert_equal(
      { "error" => "invalid_client_metadata", "error_description" => "The request body is larger than 16 KB." },
      response.parsed_body
    )
    assert_equal 0, Doorkeeper::Application.count
  end

  test "the 21st registration from one address within an hour gets 429" do
    with_rate_limit_store do
      20.times do
        register_raw CLAUDE_BODY
        assert_response :created
      end

      register_raw CLAUDE_BODY
      assert_response :too_many_requests
      assert_equal({ "error" => "too_many_requests" }, response.parsed_body)
      assert_equal 20, Doorkeeper::Application.count

      register_raw CLAUDE_BODY, remote_addr: "203.0.113.7"
      assert_response :created

      travel 61.minutes
      register_raw CLAUDE_BODY
      assert_response :created
    end
  end

  test "the 301st registration in a day gets 429 whatever address it comes from" do
    with_rate_limit_store do
      300.times do |index|
        register_raw "{}", remote_addr: "198.51.100.#{index % 250}"
        assert_response :bad_request
      end

      register_raw CLAUDE_BODY, remote_addr: "203.0.113.7"
      assert_response :too_many_requests
      assert_equal 0, Doorkeeper::Application.count
    end
  end

  private
    def register(**metadata)
      register_raw metadata.to_json
    end

    def register_raw(body, content_type: "application/json", remote_addr: "127.0.0.1")
      post "/oauth/register", params: body.dup, headers: { "Content-Type" => content_type, "REMOTE_ADDR" => remote_addr }
    end

    # The test environment's cache is a null store, which never counts. Rails
    # captured that store when the controller loaded, so its `increment` is
    # pointed at a real one here.
    def with_rate_limit_store(&block)
      store = ActiveSupport::Cache::MemoryStore.new
      Rails.cache.stub(:increment, ->(*args, **options) { store.increment(*args, **options) }, &block)
    end
end
