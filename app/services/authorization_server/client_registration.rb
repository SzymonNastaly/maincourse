module AuthorizationServer
  # RFC 7591 client metadata parsed into a public Doorkeeper application.
  #
  # Every client is public: the token endpoint auth method, grant types,
  # response types and scope a client asks for are replaced with the only ones
  # this server offers, which RFC 7591 section 2 allows. Nothing is fetched or
  # shown from `client_uri`, `logo_uri`, `jwks` and the like.
  class ClientRegistration
    MAX_REDIRECT_URIS = 5
    MAX_REDIRECT_URI_LENGTH = 2000
    MAX_NAME_LENGTH = 80

    # code: "invalid_redirect_uri" | "invalid_client_metadata"
    Error = Data.define(:code, :description)

    attr_reader :error

    # `metadata` is the parsed JSON request body, whatever it turned out to be.
    def initialize(metadata)
      @metadata = metadata
    end

    # Returns the new Doorkeeper::Application, or nil with `error` set.
    def save
      @error = validate
      return if error

      @application = Doorkeeper::Application.create!(
        name: client_name, redirect_uri: redirect_uris.join("\n"), confidential: false, scopes: ""
      )
    end

    # RFC 7591 section 3.2.1.
    def response_body
      {
        client_id: @application.uid,
        client_id_issued_at: @application.created_at.to_i,
        client_name: @application.name,
        redirect_uris:,
        grant_types: Doorkeeper.config.token_grant_types,
        response_types: Doorkeeper.config.authorization_response_types,
        token_endpoint_auth_method: "none",
        scope: Doorkeeper.config.scopes.to_s
      }
    end

    # localhost, 127.0.0.0/8 or ::1. Takes a URI.
    def self.loopback?(uri)
      host = uri.hostname
      return false if host.blank?

      host.casecmp?("localhost") || IPAddr.new(host).loopback?
    rescue IPAddr::Error
      false
    end

    private
      attr_reader :metadata

      def validate
        unless metadata.is_a?(Hash)
          return Error.new("invalid_client_metadata", "The request body must be a JSON object.")
        end
        unless redirect_uris.is_a?(Array) && redirect_uris.size.between?(1, MAX_REDIRECT_URIS)
          return Error.new("invalid_redirect_uri", "redirect_uris must be an array of 1 to #{MAX_REDIRECT_URIS} URIs.")
        end

        rejected = redirect_uris.reject { |uri| allowed_redirect_uri?(uri) }
        return if rejected.empty?

        Error.new(
          "invalid_redirect_uri",
          "Not an allowed redirect URI: #{rejected.first.to_s.truncate(200)}. " \
            "Use https, or http with a loopback host, without a fragment or user info."
        )
      end

      def redirect_uris
        metadata["redirect_uris"]
      end

      def allowed_redirect_uri?(value)
        return false unless value.is_a?(String) && value.length <= MAX_REDIRECT_URI_LENGTH

        uri = URI.parse(value)
        return false if uri.host.blank? || uri.fragment || uri.userinfo

        uri.scheme == "https" || (uri.scheme == "http" && self.class.loopback?(uri))
      rescue URI::InvalidURIError
        false
      end

      # The name is shown on the consent screen, so characters that could hide
      # or reorder text there are removed.
      def client_name
        name = metadata["client_name"]
        name = name.is_a?(String) ? name.gsub(/\p{C}/, " ").squish.first(MAX_NAME_LENGTH) : ""
        name.presence || URI.parse(redirect_uris.first).host
      end
  end
end
