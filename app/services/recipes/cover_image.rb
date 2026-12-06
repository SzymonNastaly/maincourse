require "marcel"
require "stringio"

module Recipes
  # The one way a cover image is downloaded from a URL.
  class CoverImage
    MAX_BYTES = 15.megabytes
    TYPES = Recipe::ALLOWED_IMAGE_TYPES
    USER_AGENT = "Mozilla/5.0 (compatible; Hauptgang Recipe Importer)".freeze

    # status: :attached | :skipped
    # reason: nil | :not_https | :unsafe_url | :fetch_failed | :timeout | :not_an_image | :empty | :too_large
    Outcome = Data.define(:status, :reason) do
      def attached? = status == :attached
    end

    def self.attach_from_url(recipe, url, require_https: false, total_timeout: 15)
      new(recipe, url.to_s.strip, total_timeout:).attach(require_https:)
    end

    def initialize(recipe, url, total_timeout: 15)
      @recipe = recipe
      @url = url
      @total_timeout = total_timeout
    end

    def attach(require_https:)
      return skip(:not_https) if require_https && !@url.match?(%r{\Ahttps://}i)

      response = client.get(@url)
      return skip(:fetch_failed) unless response.success?
      return skip(:empty) if response.body.blank? || response.body.bytesize.zero?

      content_type = Marcel::MimeType.for(StringIO.new(response.body))
      return skip(:not_an_image) unless TYPES.include?(content_type)

      attached = @recipe.cover_image.attach(io: StringIO.new(response.body), filename:, content_type:)
      if !attached || @recipe.errors[:cover_image].any?
        @recipe.reload
        return skip(:not_an_image)
      end

      Outcome.new(status: :attached, reason: nil)
    rescue RecipeImporters::SafeHttpClient::TimeoutError, Faraday::TimeoutError
      skip(:timeout)
    rescue RecipeImporters::SafeHttpClient::BlockedUrlError, RecipeImporters::UrlValidator::BlockedRedirect
      skip(:unsafe_url)
    rescue RecipeImporters::SafeHttpClient::ResponseTooLargeError
      skip(:too_large)
    rescue RecipeImporters::SafeHttpClient::InvalidContentTypeError
      skip(:not_an_image)
    rescue RecipeImporters::SafeHttpClient::TooManyRedirectsError, Faraday::Error, URI::InvalidURIError, Addressable::URI::InvalidURIError
      skip(:fetch_failed)
    # A cover image is optional, so a storage failure must not fail the recipe
    # save or import that asked for it.
    rescue StandardError => error
      Rails.error.report(error, handled: true, context: { recipe_id: @recipe.id })
      skip(:fetch_failed)
    end

    private

    def client
      RecipeImporters::SafeHttpClient.new(
        max_bytes: MAX_BYTES,
        allowed_content_types: TYPES,
        max_redirects: 3,
        open_timeout: 5,
        read_timeout: 10,
        total_timeout: @total_timeout,
        headers: { "User-Agent" => USER_AGENT }
      )
    end

    def filename
      File.basename(URI.parse(@url).path.to_s).presence || "cover-image"
    rescue URI::InvalidURIError
      "cover-image"
    end

    def skip(reason)
      Rails.logger.info("[Recipes::CoverImage] Skipped cover image for recipe #{@recipe.id}: #{reason}")
      Outcome.new(status: :skipped, reason:)
    end
  end
end
