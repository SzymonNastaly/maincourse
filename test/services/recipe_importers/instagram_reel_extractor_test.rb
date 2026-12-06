require "test_helper"

module RecipeImporters
  class InstagramReelExtractorTest < ActiveSupport::TestCase
    test "supports reel, reels and post URLs" do
      assert InstagramReelExtractor.supports_url?("https://www.instagram.com/reel/DRUf_pBiPdh/")
      assert InstagramReelExtractor.supports_url?("https://www.instagram.com/reels/DRUf_pBiPdh/")
      assert InstagramReelExtractor.supports_url?("https://instagram.com/p/DRUf_pBiPdh/?igsh=abc")
    end

    test "rejects profiles and other hosts" do
      assert_not InstagramReelExtractor.supports_url?("https://www.instagram.com/fabiwndrlnd/")
      assert_not InstagramReelExtractor.supports_url?("https://example.com/reel/DRUf_pBiPdh/")
      assert_not InstagramReelExtractor.supports_url?("https://notinstagram.com/p/DRUf_pBiPdh/")
    end

    test "returns instagram_no_caption when page exceeds 5MB limit" do
      url = "https://www.instagram.com/reel/DRUf_pBiPdh/"
      stub_request(:get, url).to_return(
        status: 200,
        body: "x",
        headers: { "Content-Type" => "text/html", "Content-Length" => (6.megabytes).to_s }
      )

      result = InstagramReelExtractor.new(url).extract

      assert_not result.success?
      assert_equal :instagram_no_caption, result.error_code
    end

    test "blocks SSRF targets without issuing an HTTP request" do
      url = "http://127.0.0.1/reel/DRUf_pBiPdh/"
      stub = stub_request(:get, url).to_return(status: 200, body: "<html></html>", headers: { "Content-Type" => "text/html" })

      result = InstagramReelExtractor.new(url).extract

      assert_not result.success?
      assert_equal :instagram_no_caption, result.error_code
      assert_not_requested stub
    end
  end
end
