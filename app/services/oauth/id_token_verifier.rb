module Oauth
  class IdTokenVerifier
    PROVIDERS = {
      "apple" => {
        issuers: [ "https://appleid.apple.com" ],
        jwks_url: "https://appleid.apple.com/auth/keys"
      },
      "google" => {
        issuers: [ "https://accounts.google.com", "accounts.google.com" ],
        jwks_url: "https://www.googleapis.com/oauth2/v3/certs"
      }
    }.freeze
    CLOCK_SKEW = 60
    JWKS_TTL = 1.hour
    JWKS_REFRESH_COOLDOWN = 60.seconds
    JWKS_OPEN_TIMEOUT = 5
    JWKS_READ_TIMEOUT = 5

    def self.verify!(provider:, token:, audiences:, nonce:)
      new(provider:, token:, audiences:, nonce:).verify!
    end

    def initialize(provider:, token:, audiences:, nonce:)
      @provider = provider.to_s
      @token = token.to_s
      @audiences = Array(audiences).compact_blank
      @nonce = nonce.to_s
    end

    def verify!
      configuration = PROVIDERS.fetch(provider) { raise Error, "Unsupported OAuth provider" }
      raise Error, "Missing identity token" if token.blank?
      raise UnavailableError, "OAuth provider is not configured" if audiences.empty?

      payload = decode(configuration)
      validate_claims!(payload, configuration)

      {
        uid: payload.fetch("sub"),
        email: payload.fetch("email"),
        email_verified: truthy?(payload["email_verified"]),
        name: payload["name"],
        exp: payload.fetch("exp").to_i,
        jti: payload["jti"]
      }
    rescue JWT::DecodeError, KeyError => error
      raise Error, "Invalid identity token: #{error.message}"
    end

    private
      attr_reader :provider, :token, :audiences, :nonce

      def decode(configuration)
        JWT.decode(
          token,
          nil,
          true,
          algorithms: [ "RS256" ],
          jwks: jwks_loader(configuration),
          verify_expiration: true,
          exp_leeway: CLOCK_SKEW
        ).first
      end

      def validate_claims!(payload, configuration)
        raise Error, "Invalid token issuer" unless configuration[:issuers].include?(payload["iss"])

        token_audiences = Array(payload["aud"])
        raise Error, "Invalid token audience" if (token_audiences & audiences).empty?
        if token_audiences.length > 1 && !audiences.include?(payload["azp"])
          raise Error, "Invalid token authorized party"
        end

        raise Error, "Invalid token subject" if payload["sub"].blank?
        raise Error, "Provider did not return an email" if payload["email"].blank?
        raise Error, "Provider did not verify the email" unless truthy?(payload["email_verified"])
        raise Error, "Identity token has no expiry" unless payload["exp"].present?
        raise Error, "Identity token has no issued-at time" unless payload["iat"].present?
        raise Error, "Identity token was issued in the future" if payload["iat"].to_i > Time.current.to_i + CLOCK_SKEW
        if nonce.present?
          raise Error, "Invalid OAuth nonce" unless secure_match?(payload["nonce"].to_s, nonce)
        end
      end

      def jwks_loader(configuration)
        lambda do |options|
          if options[:invalidate]
            refresh_jwks(configuration)
          else
            cached_or_fetched_jwks(configuration)
          end
        end
      end

      def cached_or_fetched_jwks(configuration)
        cached = Rails.cache.read(cache_key)
        return cached if cached.present?

        fetch_claimed = Rails.cache.write(
          cold_fetch_cooldown_key,
          true,
          unless_exist: true,
          expires_in: JWKS_REFRESH_COOLDOWN
        )
        unless fetch_claimed
          cached = Rails.cache.read(cache_key)
          return cached if cached.present?

          raise UnavailableError, "Provider signing keys are temporarily unavailable"
        end

        fetched = fetch_jwks!(configuration)
        Rails.cache.write(cache_key, fetched, expires_in: JWKS_TTL)
        Rails.cache.delete(cold_fetch_cooldown_key)
        fetched
      end

      def refresh_jwks(configuration)
        cached = Rails.cache.read(cache_key)
        cooldown_claimed = Rails.cache.write(
          refresh_cooldown_key,
          true,
          unless_exist: true,
          expires_in: JWKS_REFRESH_COOLDOWN
        )
        return cached if !cooldown_claimed && cached.present?

        fetched = fetch_jwks!(configuration)
        Rails.cache.write(cache_key, fetched, expires_in: JWKS_TTL)
        fetched
      rescue UnavailableError
        return cached if cached.present?

        raise
      end

      def fetch_jwks!(configuration)
        response = jwks_connection.get(configuration[:jwks_url])
        raise UnavailableError, "Could not fetch provider signing keys" unless response.success?

        parsed = JSON.parse(response.body)
        unless parsed.is_a?(Hash) && parsed["keys"].is_a?(Array) && parsed["keys"].any?
          raise UnavailableError, "Provider signing keys response was invalid"
        end

        JWT::JWK::Set.new(parsed)
        parsed
      rescue Faraday::Error, JSON::ParserError, JWT::JWKError => error
        raise UnavailableError, "Could not fetch provider signing keys: #{error.message}"
      end

      def jwks_connection
        Faraday.new do |faraday|
          faraday.options.open_timeout = JWKS_OPEN_TIMEOUT
          faraday.options.timeout = JWKS_READ_TIMEOUT
        end
      end

      def cache_key
        "oauth/#{provider}/jwks"
      end

      def refresh_cooldown_key
        "oauth/#{provider}/jwks_refresh_cooldown"
      end

      def cold_fetch_cooldown_key
        "oauth/#{provider}/jwks_cold_fetch_cooldown"
      end

      def truthy?(value)
        value == true || value == "true"
      end

      def secure_match?(actual, expected)
        actual.bytesize == expected.bytesize && ActiveSupport::SecurityUtils.secure_compare(actual, expected)
      end
  end
end
