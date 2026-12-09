require "test_helper"

class Oauth::IdTokenVerifierTest < ActiveSupport::TestCase
  KEY_ONE = OpenSSL::PKey::RSA.generate(2048)
  KEY_TWO = OpenSSL::PKey::RSA.generate(2048)
  JWK_ONE = JWT::JWK.new(KEY_ONE.public_key, kid: "provider-key")
  JWK_TWO = JWT::JWK.new(KEY_TWO.public_key, kid: "rotated-key")

  setup do
    @key = KEY_ONE
    @jwk = JWK_ONE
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

  test "rejects wrong audience, mismatched nonce, and expired tokens" do
    stub_jwks("https://www.googleapis.com/oauth2/v3/certs")

    [
      { token: identity_token, audiences: [ "another-client-id" ], nonce: "raw-nonce" },
      { token: identity_token, audiences: [ "google-client-id" ], nonce: "another-nonce" },
      { token: identity_token("exp" => 5.minutes.ago.to_i), audiences: [ "google-client-id" ], nonce: "raw-nonce" }
    ].each do |params|
      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(provider: "google", **params)
      end
    end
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

    [
      identity_token("aud" => [ "google-client-id", "other-client-id" ], "azp" => "other-client-id"),
      identity_token("aud" => [ "google-client-id", "other-client-id" ])
    ].each do |token|
      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(provider: "google", token:, audiences: [ "google-client-id" ], nonce: "raw-nonce")
      end
    end
  end

  test "unknown kid does not evict cached JWKS on upstream failure and obeys refresh cooldown" do
    memory_cache = ActiveSupport::Cache::MemoryStore.new
    url = "https://www.googleapis.com/oauth2/v3/certs"

    Rails.stub(:cache, memory_cache) do
      stub_jwks(url)
      result = Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token,
        audiences: [ "google-client-id" ],
        nonce: "raw-nonce"
      )
      assert_equal "provider-user-id", result[:uid]

      stub_request(:get, url).to_return(status: 500, body: "upstream error")
      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(
          provider: "google",
          token: identity_token({}, @key, "unknown-kid-1"),
          audiences: [ "google-client-id" ],
          nonce: "raw-nonce"
        )
      end
      assert_requested :get, url, times: 2

      assert_raises Oauth::Error do
        Oauth::IdTokenVerifier.verify!(
          provider: "google",
          token: identity_token({}, @key, "unknown-kid-2"),
          audiences: [ "google-client-id" ],
          nonce: "raw-nonce"
        )
      end
      assert_requested :get, url, times: 2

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

      stub_request(:get, url).to_return(
        status: 200,
        body: { keys: [ JWK_TWO.export ] }.to_json,
        headers: { "Content-Type" => "application/json" }
      )

      result = Oauth::IdTokenVerifier.verify!(
        provider: "google",
        token: identity_token({}, KEY_TWO, JWK_TWO.kid),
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
