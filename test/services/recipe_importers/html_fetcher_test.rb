require "test_helper"

module RecipeImporters
  class HtmlFetcherTest < ActiveSupport::TestCase
    test "fetches valid HTML page via SafeHttpClient" do
      stub_request(:get, "https://example.com/recipe")
        .to_return(status: 200, body: "<html><body>Recipe</body></html>", headers: { "Content-Type" => "text/html; charset=utf-8" })

      result = HtmlFetcher.new("https://example.com/recipe").fetch

      assert result.success?
      assert_equal "<html><body>Recipe</body></html>", result.body
    end

    test "returns response_too_large when SafeHttpClient raises ResponseTooLargeError" do
      client = Object.new
      def client.get(_url) = raise(SafeHttpClient::ResponseTooLargeError, "too big")

      result = HtmlFetcher.new("https://example.com/recipe", http_client: client).fetch

      assert_not result.success?
      assert_equal :response_too_large, result.error_code
    end

    test "returns invalid_content_type when SafeHttpClient raises InvalidContentTypeError" do
      client = Object.new
      def client.get(_url) = raise(SafeHttpClient::InvalidContentTypeError.new("bad type", content_type: "application/pdf"))

      result = HtmlFetcher.new("https://example.com/recipe", http_client: client).fetch

      assert_not result.success?
      assert_equal :invalid_content_type, result.error_code
    end

    test "returns too_many_redirects when SafeHttpClient raises TooManyRedirectsError" do
      client = Object.new
      def client.get(_url) = raise(SafeHttpClient::TooManyRedirectsError, "loop")

      result = HtmlFetcher.new("https://example.com/recipe", http_client: client).fetch

      assert_not result.success?
      assert_equal :too_many_redirects, result.error_code
    end

    test "returns timeout when SafeHttpClient raises TimeoutError" do
      client = Object.new
      def client.get(_url) = raise(SafeHttpClient::TimeoutError, "slow")

      result = HtmlFetcher.new("https://example.com/recipe", http_client: client).fetch

      assert_not result.success?
      assert_equal :timeout, result.error_code
    end

    test "returns fetch_failed when SafeHttpClient raises BlockedUrlError" do
      client = Object.new
      def client.get(_url) = raise(SafeHttpClient::BlockedUrlError, "private ip")

      result = HtmlFetcher.new("https://example.com/recipe", http_client: client).fetch

      assert_not result.success?
      assert_equal :fetch_failed, result.error_code
    end
  end
end
