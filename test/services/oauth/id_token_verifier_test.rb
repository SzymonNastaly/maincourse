require "test_helper"

class Oauth::IdTokenVerifierTest < ActiveSupport::TestCase
  setup do
    @key = OpenSSL::PKey::RSA.generate(2048)
    @jwk = JWT::JWK.new(@key.public_key, kid: "provider-key")
    Rails.cache.delete("oauth/google/jwks")
    Rails.cache.delete("oauth/apple/jwks")
  end

  test "verifies a Google identity token" do
    stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    result = Oauth::IdTokenVerifier.verify!(
      provider: "google",
      token: identity_token,
      audiences: [ "google-client-id" ],
      nonce: "raw-nonce"
    )

    assert_equal "provider-user-id", result[:uid]
    assert_equal "person@example.com", result[:email]
    assert result[:email_verified]
    assert_equal "Test Person", result[:name]
    assert_kind_of Integer, result[:exp]
  end

  test "accepts Apple's string email verification claim" do
    stub_jwks("https://appleid.apple.com/auth/keys")
    token = identity_token(
      "iss" => "https://appleid.apple.com",
      "aud" => "app.hauptgang.ios",
      "email_verified" => "true",
      "nonce" => "hashed-nonce"
    )

    result = Oauth::IdTokenVerifier.verify!(
      provider: "apple",
      token:,
      audiences: [ "app.hauptgang.ios" ],
      nonce: "hashed-nonce"
    )

    assert_equal "provider-user-id", result[:uid]
  end

  test "rejects a token for another audience" do
    stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    assert_raises Oauth::Error do
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "another-client-id" ],
        nonce: "raw-nonce"
      )
    end
  end

  test "rejects a mismatched nonce" do
    stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    assert_raises Oauth::Error do
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "google-client-id" ],
        nonce: "another-nonce"
      )
    end
  end

  test "rejects an expired token" do
    request = stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    assert_raises Oauth::Error do
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token("exp" => 5.minutes.ago.to_i),
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
    end

    assert_requested request, times: 1
  end

  test "validates azp for multi-audience tokens while allowing single-audience Android azp" do
    stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    single_aud_result = Oauth::IdTokenVerifier.verify!(
      provider: "google",
      token: identity_token("aud" => "google-client-id", "azp" => "android-client-id"),
      audiences: [ "google-client-id" ],
      nonce: "raw-nonce"
    )
    assert_equal "provider-user-id", single_aud_result[:uid]

    multi_aud_result = Oauth::IdTokenVerifier.verify!(
      provider: "google",
      token: identity_token("aud" => [ "google-client-id", "other-client-id" ], "azp" => "google-client-id"),
      audiences: [ "google-client-id" ],
      nonce: "raw-nonce"
    )
    assert_equal "provider-user-id", multi_aud_result[:uid]

    assert_raises Oauth::Error do
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token("aud" => [ "google-client-id", "other-client-id" ], "azp" => "other-client-id"),
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
    end

    assert_raises Oauth::Error do
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token("aud" => [ "google-client-id", "other-client-id" ]),
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
    end
  end

  test "unknown kid does not evict cached JWKS on upstream failure and obeys refresh cooldown" do
    memory_cache = ActiveSupport::Cache::MemoryStore.new
    url = "https://www.googleapis.com/oauth2/v3/certs"

    Rails.stub(:cache, memory_cache) do
      # Prime cache with valid JWKS
      stub_jwks(url)
      result = Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
      assert_equal "provider-user-id", result[:uid]

      # Upstream outage during unknown kid refresh must preserve cached keys
      stub_request(:get, url).to_return(status: 500, body: "upstream error")
      unknown_kid_token = identity_token({}, @key, "unknown-kid-1")

      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(
          provider: "google",
          token: unknown_kid_token,
          audiences: [ "google-client-id" ],
          nonce: "raw-nonce"
        )
      end
      assert_requested :get, url, times: 2

      # Second unknown kid within cooldown does not hit upstream at all
      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(
          provider: "google",
          token: identity_token({}, @key, "unknown-kid-2"),
          audiences: [ "google-client-id" ],
          nonce: "raw-nonce"
        )
      end
      assert_requested :get, url, times: 2

      # Legitimate token still verifies using preserved cached JWKS without hitting upstream
      valid_result = Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
      assert_equal "provider-user-id", valid_result[:uid]
      assert_requested :get, url, times: 2
    end
  end

  test "rotates JWKS after refresh cooldown expires" do
    memory_cache = ActiveSupport::Cache::MemoryStore.new
    url = "https://www.googleapis.com/oauth2/v3/certs"

    Rails.stub(:cache, memory_cache) do
      stub_jwks(url)
      Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )

      new_key = OpenSSL::PKey::RSA.generate(2048)
      new_jwk = JWT::JWK.new(new_key.public_key, kid: "rotated-key")
      stub_request(:get, url).to_return(
        status: 200,
        body: { keys: [ new_jwk.export ] }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      rotated_token = identity_token({}, new_key, new_jwk.kid)
      result = Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: rotated_token,
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
      assert_equal "provider-user-id", result[:uid]
    end
  end

  private
    def identity_token(overrides = {}, signing_key = @key, kid = @jwk.kid)
      payload = {
        "iss" => "https://accounts.google.com",
        "aud" => "google-client-id",
        "sub" => "provider-user-id",
        "email" => "person@example.com",
        "email_verified" => true,
        "name" => "Test Person",
        "nonce" => "raw-nonce",
        "iat" => Time.current.to_i,
        "exp" => 5.minutes.from_now.to_i
      }.merge(overrides)

      JWT.encode(payload, signing_key, "RS256", kid: kid)
    end

    def stub_jwks(url)
      stub_request(:get, url).to_return(
        status: 200,
        body: { keys: [ @jwk.export ] }.to_json,
        headers: { "Content-Type" => "application/json" }
      )
    end
end
