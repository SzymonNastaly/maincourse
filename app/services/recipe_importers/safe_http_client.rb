require "faraday"
require "faraday/net_http"
require "resolv"
require "uri"

module RecipeImporters
  # SSRF-safe, IP-pinning, streaming-bounded HTTP client.
  # Validates the initial URL and every redirect hop with UrlValidator,
  # pins the validated IP onto Net::HTTP#ipaddr to prevent DNS rebinding,
  # and enforces response content-type, decoded byte-size, and total wall-clock limits.
  class SafeHttpClient
    class Error < StandardError; end
    class BlockedUrlError < Error; end
    class TooManyRedirectsError < Error; end
    class ResponseTooLargeError < Error; end
    class TimeoutError < Error; end

    class InvalidContentTypeError < Error
      attr_reader :content_type

      def initialize(message, content_type: nil)
        super(message)
        @content_type = content_type
      end
    end

    Response = Data.define(:status, :headers, :body, :final_url) do
      def success?
        status.between?(200, 299)
      end
    end

    DEFAULT_MAX_REDIRECTS = 5
    DEFAULT_OPEN_TIMEOUT = 5
    DEFAULT_READ_TIMEOUT = 10
    DEFAULT_TOTAL_TIMEOUT = 15
    REDIRECT_STATUSES = [ 301, 302, 303, 307, 308 ].freeze

    def self.get(url, max_bytes:, allowed_content_types: nil, max_redirects: DEFAULT_MAX_REDIRECTS,
                 open_timeout: DEFAULT_OPEN_TIMEOUT, read_timeout: DEFAULT_READ_TIMEOUT,
                 total_timeout: DEFAULT_TOTAL_TIMEOUT, headers: {}, params: nil, resolver: Resolv)
      new(
        max_bytes: max_bytes,
        allowed_content_types: allowed_content_types,
        max_redirects: max_redirects,
        open_timeout: open_timeout,
        read_timeout: read_timeout,
        total_timeout: total_timeout,
        headers: headers,
        resolver: resolver
      ).get(url, params: params)
    end

    def initialize(max_bytes: nil, allowed_content_types: nil, max_redirects: DEFAULT_MAX_REDIRECTS,
                   open_timeout: DEFAULT_OPEN_TIMEOUT, read_timeout: DEFAULT_READ_TIMEOUT,
                   total_timeout: DEFAULT_TOTAL_TIMEOUT, headers: {}, resolver: Resolv)
      @max_bytes = max_bytes
      @allowed_content_types = allowed_content_types
      @max_redirects = max_redirects
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @total_timeout = total_timeout
      @headers = headers
      @resolver = resolver
    end

    def get(url, max_bytes: @max_bytes, allowed_content_types: @allowed_content_types,
            max_redirects: @max_redirects, open_timeout: @open_timeout,
            read_timeout: @read_timeout, total_timeout: @total_timeout,
            headers: @headers, params: nil, resolver: @resolver)
      raise ArgumentError, "max_bytes is required" if max_bytes.nil?

      started_at = monotonic_now
      current_url = url.to_s
      redirects = 0

      loop do
        remaining = remaining_timeout(started_at, total_timeout)
        raise TimeoutError, "Request exceeded total timeout of #{total_timeout}s" if remaining <= 0

        validation = UrlValidator.new(current_url, resolver: resolver).validate
        raise BlockedUrlError, validation.error unless validation.success?

        remaining = remaining_timeout(started_at, total_timeout)
        raise TimeoutError, "Request exceeded total timeout of #{total_timeout}s" if remaining <= 0

        hop_response = perform_hop(
          current_url,
          resolved_ip: validation.resolved_ip,
          max_bytes: max_bytes,
          allowed_content_types: allowed_content_types,
          open_timeout: [ open_timeout, remaining ].min,
          read_timeout: [ read_timeout, remaining ].min,
          started_at: started_at,
          total_timeout: total_timeout,
          headers: headers,
          params: redirects.zero? ? params : nil
        )

        if REDIRECT_STATUSES.include?(hop_response.status) && hop_response.headers["location"].present?
          if redirects >= max_redirects
            raise TooManyRedirectsError, "Too many redirects (max #{max_redirects})"
          end

          current_url = resolve_redirect_url(current_url, hop_response.headers["location"])
          redirects += 1
          next
        end

        return hop_response
      end
    end

    private

    def perform_hop(current_url, resolved_ip:, max_bytes:, allowed_content_types:,
                    open_timeout:, read_timeout:, started_at:, total_timeout:, headers:, params:)
      conn = Faraday.new do |f|
        f.proxy = nil
        f.options.open_timeout = open_timeout
        f.options.read_timeout = read_timeout
        f.options.timeout = read_timeout
        f.adapter :net_http do |http|
          http.ipaddr = resolved_ip if resolved_ip.present?
        end
      end

      buffer = String.new(encoding: Encoding::BINARY)
      total_bytes = 0
      checked_headers = false

      response = conn.get(current_url) do |req|
        headers.each { |key, value| req.headers[key] = value }
        req.params.update(params) if params.present?
        req.options.on_data = proc do |chunk, _overall_received_bytes, env|
          if monotonic_now - started_at > total_timeout
            raise TimeoutError, "Request exceeded total timeout of #{total_timeout}s"
          end

          if !checked_headers && env
            checked_headers = true
            check_response_headers!(env.status.to_i, env.response_headers || {}, max_bytes:, allowed_content_types:)
          end

          if chunk && !chunk.empty?
            total_bytes += chunk.bytesize
            if total_bytes > max_bytes
              raise ResponseTooLargeError, "Response body exceeded limit of #{max_bytes} bytes"
            end

            buffer << chunk.b
          end
        end
      end

      unless checked_headers
        check_response_headers!(response.status.to_i, response.headers || {}, max_bytes:, allowed_content_types:)
      end

      body = decode_body_encoding(buffer, response.headers["content-type"])
      Response.new(status: response.status, headers: response.headers, body: body, final_url: current_url)
    end

    def check_response_headers!(status, response_headers, max_bytes:, allowed_content_types:)
      if status.between?(200, 299) && allowed_content_types.present?
        content_type = response_headers["content-type"].to_s
        unless valid_content_type?(content_type, allowed_content_types)
          raise InvalidContentTypeError.new(
            "Unsupported content type: #{content_type}",
            content_type: content_type
          )
        end
      end

      content_length = response_headers["content-length"]
      if content_length.present? && content_length.to_i > max_bytes
        raise ResponseTooLargeError, "Response Content-Length #{content_length} exceeds limit of #{max_bytes} bytes"
      end
    end

    def valid_content_type?(content_type, allowed_content_types)
      media_type = extract_media_type(content_type)
      return false if media_type.blank?

      allowed_content_types.any? do |allowed|
        allowed_str = allowed.to_s.downcase
        if allowed_str.end_with?("/")
          media_type.start_with?(allowed_str)
        else
          media_type == allowed_str
        end
      end
    end

    def extract_media_type(content_type)
      content_type.to_s.split(";").first.to_s.strip.downcase
    end

    def decode_body_encoding(buffer, content_type)
      if (match = /\bcharset=([^;]+)/i.match(content_type.to_s))
        charset = match[1].strip.delete_prefix('"').delete_suffix('"')
        begin
          encoding = Encoding.find(charset)
          return buffer.force_encoding(encoding)
        rescue ArgumentError
          # Fall through to default handling for unknown charsets
        end
      end

      media_type = extract_media_type(content_type)
      if media_type.start_with?("text/") || media_type == "application/xhtml+xml" || media_type == "application/json"
        utf8_candidate = buffer.dup.force_encoding(Encoding::UTF_8)
        return utf8_candidate if utf8_candidate.valid_encoding?
      end

      buffer
    end

    def resolve_redirect_url(current_url, location)
      URI.join(current_url, location.to_s.strip).to_s
    rescue URI::InvalidURIError => error
      raise BlockedUrlError, "Invalid redirect URL: #{error.message}"
    end

    def remaining_timeout(started_at, total_timeout)
      total_timeout - (monotonic_now - started_at)
    end

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
