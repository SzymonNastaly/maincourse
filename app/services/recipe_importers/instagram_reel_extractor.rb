require "faraday"
require "nokogiri"

module RecipeImporters
  # Extracts recipe data from Instagram reels via the caption in the public page's
  # og:description: the one the client read on the device when given, otherwise one we
  # fetch ourselves. When Instagram serves a login page instead of the post there is no
  # caption, and the import fails.
  class InstagramReelExtractor
    Result = RecipeImporter::Result

    USER_AGENT = "Mozilla/5.0 (compatible; Hauptgang Instagram Importer)"
    MAX_RESPONSE_SIZE = 5.megabytes
    ALLOWED_CONTENT_TYPES = %w[text/html application/xhtml+xml].freeze

    def self.supports_url?(url)
      uri = URI.parse(url.to_s)
      host = uri.host.to_s.downcase
      return false unless host == "instagram.com" || host.end_with?(".instagram.com")

      path = uri.path.to_s
      path.include?("/reel/") || path.include?("/reels/") || path.include?("/p/")
    rescue URI::InvalidURIError
      false
    end

    def initialize(url, page_description: nil, http_client: nil)
      @url = url
      @page_description = page_description.to_s.strip.presence
      @http_client = http_client || build_page_client
    end

    def extract
      return failure("Please enter a URL", :blank_url) if @url.blank?

      caption, image_url = @page_description ? [ @page_description, nil ] : fetch_page_caption
      return failure("Instagram caption missing", :instagram_no_caption) if caption.blank?

      service_result = RecipeLlmService.new(caption, prompt_type: :raw_text, source_url: @url).extract
      Result.new(
        success?: service_result.success?,
        recipe_attributes: service_result.success? ? service_result.recipe_attributes : {},
        cover_image_url: image_url,
        error: service_result.error,
        error_code: service_result.error_code
      )
    rescue StandardError => error
      Rails.logger.error "[InstagramReelExtractor] Unexpected error for #{sanitized_url}: #{error.class} - #{error.message}"
      failure("Instagram import failed", :instagram_failed)
    end

    private

    def fetch_page_caption
      response = @http_client.get(sanitized_url)
      unless response.status == 200
        Rails.logger.info "[InstagramReelExtractor] Page fetch HTTP #{response.status} for #{sanitized_url}"
        return [ nil, nil ]
      end

      doc = Nokogiri::HTML(response.body)
      [ "og:description", "og:image" ].map { |property| doc.at_css(%(meta[property="#{property}"]))&.[]("content").to_s.strip.presence }
    rescue SafeHttpClient::Error, Faraday::Error => error
      Rails.logger.info "[InstagramReelExtractor] Page fetch failed for #{sanitized_url}: #{error.class}"
      [ nil, nil ]
    end

    def build_page_client
      SafeHttpClient.new(
        max_bytes: MAX_RESPONSE_SIZE,
        allowed_content_types: ALLOWED_CONTENT_TYPES,
        max_redirects: 0,
        open_timeout: 5,
        read_timeout: 10,
        total_timeout: 15,
        headers: { "User-Agent" => USER_AGENT }
      )
    end

    def sanitized_url
      UrlValidator.sanitize_for_log(@url)
    end

    def failure(message, code)
      Result.new(success?: false, recipe_attributes: {}, cover_image_url: nil, error: message, error_code: code)
    end
  end
end
