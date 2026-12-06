require "faraday"
require "faraday/follow_redirects"

module RecipeImporters
  class HtmlFetcher
    Result = Data.define(:success?, :body, :error, :error_code)

    MAX_RESPONSE_SIZE = 5.megabytes
    ALLOWED_CONTENT_TYPES = %w[text/html application/xhtml+xml].freeze

    def initialize(url, http_client: nil, log_prefix: "HtmlFetcher")
      @url = url
      @http_client = http_client || default_http_client
      @log_prefix = log_prefix
    end

    def fetch
      response = @http_client.get(@url)

      unless response.success?
        Rails.logger.info "[#{@log_prefix}] HTTP #{response.status} for #{sanitized_url}"
        return failure("Could not fetch the page", :fetch_failed)
      end

      unless valid_content_type?(response)
        Rails.logger.info "[#{@log_prefix}] Invalid content-type for #{sanitized_url}: #{response.headers['content-type']}"
        return failure("The URL does not appear to be a web page", :invalid_content_type)
      end

      body = response.body
      body_size = body.bytesize

      if body_size > MAX_RESPONSE_SIZE
        Rails.logger.info "[#{@log_prefix}] Response too large for #{sanitized_url}: #{body_size} bytes"
        return failure("The page is too large to process", :response_too_large)
      end

      Result.new(success?: true, body: body, error: nil, error_code: nil)
    rescue SafeHttpClient::TooManyRedirectsError, Faraday::FollowRedirects::RedirectLimitReached
      Rails.logger.info "[#{@log_prefix}] Too many redirects for #{sanitized_url}"
      failure("Too many redirects", :too_many_redirects)
    rescue SafeHttpClient::TimeoutError, Faraday::TimeoutError
      Rails.logger.info "[#{@log_prefix}] Timeout for #{sanitized_url}"
      failure("The page took too long to load", :timeout)
    rescue SafeHttpClient::ResponseTooLargeError
      Rails.logger.info "[#{@log_prefix}] Response too large for #{sanitized_url}"
      failure("The page is too large to process", :response_too_large)
    rescue SafeHttpClient::InvalidContentTypeError => error
      Rails.logger.info "[#{@log_prefix}] Invalid content-type for #{sanitized_url}: #{error.content_type}"
      failure("The URL does not appear to be a web page", :invalid_content_type)
    rescue Faraday::ConnectionFailed
      Rails.logger.info "[#{@log_prefix}] Connection failed for #{sanitized_url}"
      failure("Could not connect to the server", :connection_failed)
    rescue SafeHttpClient::Error, Faraday::Error, URI::InvalidURIError, Addressable::URI::InvalidURIError => error
      Rails.logger.info "[#{@log_prefix}] Fetch error for #{sanitized_url}: #{error.class}"
      failure("Could not fetch the page", :fetch_failed)
    end

    private

    def default_http_client
      SafeHttpClient.new(
        max_bytes: MAX_RESPONSE_SIZE,
        allowed_content_types: ALLOWED_CONTENT_TYPES
      )
    end

    def valid_content_type?(response)
      media_type = response.headers["content-type"].to_s.split(";").first.to_s.strip.downcase
      ALLOWED_CONTENT_TYPES.include?(media_type)
    end

    def sanitized_url
      UrlValidator.sanitize_for_log(@url)
    end

    def failure(message, code)
      Result.new(success?: false, body: nil, error: message, error_code: code)
    end
  end
end
