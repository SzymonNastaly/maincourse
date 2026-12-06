module AuthorizationServer
  # RFC 7591 dynamic client registration. Open to anyone, so it is rate limited
  # and AuthorizationServer::PruneJob removes clients nobody authorized.
  class RegistrationsController < ActionController::API
    MAX_BODY_BYTES = 16.kilobytes

    # Every Claude user registers from the same few Anthropic addresses, so the
    # per-address limit is shared between them and a global limit backs it up.
    rate_limit to: 20, within: 1.hour, name: "per-ip", with: :render_rate_limited
    rate_limit to: 300, within: 1.day, name: "global", by: -> { "all" }, with: :render_rate_limited

    # POST /oauth/register
    def create
      response.headers["Cache-Control"] = "no-store"
      if request.raw_post.bytesize > MAX_BODY_BYTES
        return refuse(ClientRegistration::Error.new("invalid_client_metadata", "The request body is larger than 16 KB."))
      end

      registration = ClientRegistration.new(client_metadata)
      if registration.save
        render json: registration.response_body, status: :created
      else
        refuse registration.error
      end
    end

    private
      # Read from the raw body so that a client that omits the JSON content type
      # still registers.
      def client_metadata
        JSON.parse(request.raw_post)
      rescue JSON::ParserError
        nil
      end

      def refuse(error)
        render json: { error: error.code, error_description: error.description }, status: :bad_request
      end

      def render_rate_limited
        render json: { error: "too_many_requests" }, status: :too_many_requests
      end
  end
end
