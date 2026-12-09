require "test_helper"

module RecipeImporters
  class YoutubeVideoExtractorTest < ActiveSupport::TestCase
    test "matches supported YouTube video URLs and rejects unsupported ones" do
      %w[
        https://www.youtube.com/watch?v=dQw4w9WgXcQ
        https://www.youtube.com/shorts/dQw4w9WgXcQ
        https://youtu.be/dQw4w9WgXcQ
        https://www.youtube.com/embed/dQw4w9WgXcQ
        https://www.youtube.com/live/dQw4w9WgXcQ
        https://m.youtube.com/watch?v=dQw4w9WgXcQ
        https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=120
      ].each do |url|
        assert YoutubeVideoExtractor.supports_url?(url), "Expected #{url} to be supported"
      end

      [
        "https://vimeo.com/12345",
        "https://www.youtube.com/@username",
        "https://www.youtube.com/",
        "not a url at all ://"
      ].each do |url|
        assert_not YoutubeVideoExtractor.supports_url?(url), "Expected #{url} to be rejected"
      end
    end

    test "extracts video IDs across supported URL formats" do
      {
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ" => "dQw4w9WgXcQ",
        "https://www.youtube.com/shorts/abc123XYZ_-" => "abc123XYZ_-",
        "https://youtu.be/dQw4w9WgXcQ" => "dQw4w9WgXcQ",
        "https://example.com/page" => nil
      }.each do |url, expected_id|
        if expected_id.nil?
          assert_nil YoutubeVideoExtractor.video_id_from_url(url)
        else
          assert_equal expected_id, YoutubeVideoExtractor.video_id_from_url(url)
        end
      end
    end

    test "extracts recipe and cover thumbnail from YouTube video description" do
      stub_youtube_video_api(
        "abc123",
        description: "My Pasta Recipe\n\nIngredients:\n- 500g pasta\n- 2 cloves garlic",
        thumbnail_url: "https://i.ytimg.com/vi/abc123/maxresdefault.jpg"
      )
      stub_youtube_comments_api("abc123")
      stub_llm_response(name: "My Pasta Recipe", ingredients: [ "500g pasta", "2 cloves garlic" ], instructions: [ "Boil pasta" ])

      result = build_extractor("https://www.youtube.com/watch?v=abc123").extract

      assert result.success?
      assert_equal "My Pasta Recipe", result.recipe_attributes[:name]
      assert_equal [ "500g pasta", "2 cloves garlic" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
      assert_equal "https://i.ytimg.com/vi/abc123/maxresdefault.jpg", result.cover_image_url
    end

    test "extracts from author comment when description is empty for shorts" do
      stub_youtube_video_api("abc123", description: "", channel_id: "UC_chef")
      stub_youtube_comments_api("abc123", comments: [
        build_comment(author_channel_id: "UC_chef", text: "Recipe:\n- 1 cup rice\n- Cook for 20 min")
      ])
      stub_llm_response(name: "Rice", ingredients: [ "1 cup rice" ], instructions: [ "Cook for 20 min" ])

      result = build_extractor("https://www.youtube.com/shorts/abc123").extract

      assert result.success?
    end

    test "succeeds when comments API returns 403" do
      stub_youtube_video_api("abc123", description: "Recipe in description")
      stub_youtube_comments_api_raw("abc123", status: 403)
      stub_llm_response(name: "Recipe", ingredients: [ "1 thing" ], instructions: [ "Do it" ])

      result = build_extractor("https://www.youtube.com/watch?v=abc123").extract

      assert result.success?
    end

    test "returns failure for missing API key, missing video, empty text, API error, and timeout" do
      missing_key = build_extractor("https://www.youtube.com/watch?v=abc123", api_key: nil).extract
      assert_not missing_key.success?
      assert_equal :youtube_missing_api_key, missing_key.error_code

      stub_youtube_video_api_raw("abc123", body: { "items" => [] })
      not_found = build_extractor("https://www.youtube.com/watch?v=abc123").extract
      assert_not not_found.success?
      assert_equal :youtube_video_not_found, not_found.error_code

      stub_youtube_video_api("abc123", description: "", channel_id: "UC_chef")
      stub_youtube_comments_api("abc123", comments: [])
      empty = build_extractor("https://www.youtube.com/watch?v=abc123").extract
      assert_not empty.success?
      assert_equal :youtube_no_description, empty.error_code

      stub_youtube_video_api_raw("abc123", status: 403)
      forbidden = build_extractor("https://www.youtube.com/watch?v=abc123").extract
      assert_not forbidden.success?
      assert_equal :youtube_fetch_failed, forbidden.error_code

      stub_youtube_video_api_timeout("abc123")
      timed_out = build_extractor("https://www.youtube.com/watch?v=abc123").extract
      assert_not timed_out.success?
      assert_includes [ :youtube_timeout, :youtube_connection_failed ], timed_out.error_code
    end

    private

    API_KEY = "test-youtube-api-key"
    DEFAULT_CHANNEL_ID = "UC_default_channel"

    def build_extractor(url, api_key: API_KEY)
      extractor = YoutubeVideoExtractor.new(url)
      extractor.define_singleton_method(:youtube_api_key) { api_key }
      extractor
    end

    def stub_youtube_video_api(video_id, description: "A recipe", thumbnail_url: "https://i.ytimg.com/vi/test/hqdefault.jpg", channel_id: DEFAULT_CHANNEL_ID)
      body = {
        "items" => [ {
          "snippet" => {
            "description" => description,
            "channelId" => channel_id,
            "thumbnails" => { "high" => { "url" => thumbnail_url } }
          }
        } ]
      }
      stub_youtube_video_api_raw(video_id, body: body)
    end

    def stub_youtube_video_api_raw(video_id, body: {}, status: 200)
      stub_request(:get, "https://www.googleapis.com/youtube/v3/videos")
        .with(query: { "part" => "snippet", "id" => video_id, "key" => API_KEY })
        .to_return(status: status, body: body.to_json, headers: { "Content-Type" => "application/json" })
    end

    def stub_youtube_video_api_timeout(video_id)
      stub_request(:get, "https://www.googleapis.com/youtube/v3/videos")
        .with(query: { "part" => "snippet", "id" => video_id, "key" => API_KEY })
        .to_timeout
    end

    def stub_youtube_comments_api(video_id, comments: [])
      stub_youtube_comments_api_raw(video_id, body: { "items" => comments })
    end

    def stub_youtube_comments_api_raw(video_id, body: {}, status: 200)
      stub_request(:get, "https://www.googleapis.com/youtube/v3/commentThreads")
        .with(query: { "part" => "snippet", "videoId" => video_id, "order" => "relevance", "textFormat" => "plainText", "maxResults" => "5", "key" => API_KEY })
        .to_return(status: status, body: body.to_json, headers: { "Content-Type" => "application/json" })
    end

    def build_comment(author_channel_id:, text:)
      {
        "snippet" => {
          "topLevelComment" => {
            "snippet" => {
              "textOriginal" => text,
              "authorChannelId" => { "value" => author_channel_id }
            }
          }
        }
      }
    end
  end
end
