require "test_helper"

class RecipeImporterTest < ActiveSupport::TestCase
  test "returns error for blank URL" do
    result = RecipeImporter.new("").import
    assert_not result.success?
    assert_equal "Please enter a URL", result.error
    assert_equal :blank_url, result.error_code
  end

  test "blocks invalid and SSRF URLs" do
    [ "http://localhost/recipe", "not-a-valid-url" ].each do |url|
      result = RecipeImporter.new(url).import
      assert_not result.success?
      assert_equal :invalid_url, result.error_code
    end
  end

  test "propagates HTTP fetch errors, timeouts, and non-HTML responses" do
    stub_request(:get, "https://example.com/missing")
      .to_return(status: 404, headers: { "Content-Type" => "text/html" })
    missing = RecipeImporter.new("https://example.com/missing").import
    assert_not missing.success?
    assert_equal :fetch_failed, missing.error_code

    stub_request(:get, "https://example.com/slow").to_raise(Faraday::TimeoutError)
    slow = RecipeImporter.new("https://example.com/slow").import
    assert_not slow.success?
    assert_equal :timeout, slow.error_code

    stub_request(:get, "https://example.com/api.json")
      .to_return(status: 200, body: "{}", headers: { "Content-Type" => "application/json" })
    non_html = RecipeImporter.new("https://example.com/api.json").import
    assert_not non_html.success?
    assert_equal :invalid_content_type, non_html.error_code
  end

  test "successfully extracts recipe from JSON-LD" do
    html = <<~HTML
      <html><head><script type="application/ld+json">
        {"@type": "Recipe", "name": "Test Recipe", "recipeIngredient": ["1 cup flour"], "recipeInstructions": ["Mix well"]}
      </script></head><body></body></html>
    HTML
    stub_request(:get, "https://example.com/recipe")
      .to_return(status: 200, body: html, headers: { "Content-Type" => "text/html" })

    result = RecipeImporter.new("https://example.com/recipe").import

    assert result.success?
    assert_equal "Test Recipe", result.recipe_attributes[:name]
    assert_equal [ "1 cup flour" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
    assert_equal [ "Mix well" ], result.recipe_attributes[:instructions]
    assert_equal "https://example.com/recipe", result.recipe_attributes[:source_url]
  end

  test "returns error when all extraction methods fail" do
    stub_request(:get, "https://example.com/page")
      .to_return(status: 200, body: "<html><body><h1>Just a regular page</h1></body></html>", headers: { "Content-Type" => "text/html" })
    stub_llm_no_recipe_found

    result = RecipeImporter.new("https://example.com/page").import

    assert_not result.success?
    assert_match(/all extraction methods failed/i, result.error)
    assert_equal :no_recipe_found, result.error_code
  end

  test "imports instagram reel from the public page caption" do
    url = "https://www.instagram.com/reel/DRUf_pBiPdh/"
    page = <<~HTML
      <html><head>
        <meta property="og:description" content="26K likes, 272 comments - chef on November 21, 2025: &quot;Garlic pasta &#x1f35d;&#10;- 200g spaghetti&#10;1. Boil&quot;. " />
        <meta property="og:image" content="https://scontent.cdninstagram.com/cover.jpg?a=1&amp;b=2" />
      </head><body></body></html>
    HTML
    stub_request(:get, url).to_return(status: 200, body: page, headers: { "Content-Type" => "text/html" })
    stub_llm_response(name: "Garlic Pasta", ingredients: [ "200g spaghetti" ], instructions: [ "Boil" ])

    result = RecipeImporter.new(url).import

    assert result.success?
    assert_equal "Garlic Pasta", result.recipe_attributes[:name]
    assert_equal "https://scontent.cdninstagram.com/cover.jpg?a=1&b=2", result.cover_image_url
    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) { |request| request.body.include?("Garlic pasta 🍝") }
  end

  test "fails instagram import on login redirect or missing caption" do
    login_url = "https://www.instagram.com/p/DRUf_pBiPdh/"
    stub_request(:get, login_url).to_return(status: 302, headers: { "Location" => "https://www.instagram.com/accounts/login/" })

    login_result = RecipeImporter.new(login_url).import
    assert_not login_result.success?
    assert_equal :instagram_no_caption, login_result.error_code
    assert_not_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT)

    empty_url = "https://www.instagram.com/reel/DRUf_pBiPdh/"
    stub_request(:get, empty_url).to_return(
      status: 200,
      body: %(<html><head><meta property="og:description" content=" " /></head><body></body></html>),
      headers: { "Content-Type" => "text/html" }
    )

    empty_result = RecipeImporter.new(empty_url).import
    assert_not empty_result.success?
    assert_equal :instagram_no_caption, empty_result.error_code
  end

  test "imports tiktok video and photo posts directly via oembed" do
    [
      "https://www.tiktok.com/@creator/video/1234567890",
      "https://www.tiktok.com/@creator/photo/1234567890"
    ].each do |url|
      stub_tiktok_oembed(url, title: "Test Recipe\n- 1 cup flour", thumbnail_url: "https://p16-sign-va.tiktokcdn.com/cover.jpeg")
      stub_llm_response(name: "Test Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ])

      result = RecipeImporter.new(url).import

      assert result.success?, "Expected #{url} to import"
      assert_equal "Test Recipe", result.recipe_attributes[:name]
      assert_equal "https://p16-sign-va.tiktokcdn.com/cover.jpeg", result.cover_image_url
    end
  end

  test "resolves tiktok short link redirects to canonical url" do
    short_url = "https://vm.tiktok.com/ZNRu1v3Hq/"
    canonical_url = "https://www.tiktok.com/@creator/video/1234567890"

    stub_tiktok_oembed(short_url, status: 404, body: "", content_type: "text/plain")
    stub_request(:get, short_url).to_return(status: 302, headers: { "Location" => canonical_url })
    stub_request(:get, canonical_url).to_return(status: 200, body: "<html></html>", headers: { "Content-Type" => "text/html" })
    stub_tiktok_oembed(canonical_url, title: "Redirected Recipe\n- 2 eggs", thumbnail_url: "https://p16-sign-va.tiktokcdn.com/redirected.jpeg")
    stub_llm_response(name: "Redirected Recipe", ingredients: [ "2 eggs" ], instructions: [ "Whisk" ])

    result = RecipeImporter.new(short_url).import

    assert result.success?
    assert_equal "Redirected Recipe", result.recipe_attributes[:name]
    assert_equal "https://p16-sign-va.tiktokcdn.com/redirected.jpeg", result.cover_image_url
  end

  test "rejects non-tiktok and private-IP redirects for tiktok short links" do
    short_url = "https://vm.tiktok.com/ZNRu1v3Hq/"
    redirected_url = "https://example.com/not-tiktok"

    stub_tiktok_oembed(short_url, status: 404, body: "", content_type: "text/plain")
    stub_request(:get, short_url).to_return(status: 302, headers: { "Location" => redirected_url })
    stub_request(:get, redirected_url).to_return(status: 200, body: "<html></html>", headers: { "Content-Type" => "text/html" })

    non_tiktok = RecipeImporter.new(short_url).import
    assert_not non_tiktok.success?
    assert_equal :tiktok_fetch_failed, non_tiktok.error_code
    assert_not_requested(:get, "https://www.tiktok.com/oembed", query: { "url" => redirected_url })

    internal_url = "http://169.254.169.254/latest/meta-data/"
    stub_request(:get, short_url).to_return(status: 302, headers: { "Location" => internal_url })
    internal = stub_request(:get, internal_url).to_return(status: 200, body: "<html></html>", headers: { "Content-Type" => "text/html" })

    ssrf = RecipeImporter.new(short_url).import
    assert_not ssrf.success?
    assert_equal :tiktok_fetch_failed, ssrf.error_code
    assert_not_requested internal
  end

  test "returns errors for missing tiktok caption and invalid oembed JSON" do
    url = "https://www.tiktok.com/@creator/video/1234567890"

    stub_tiktok_oembed(url, title: " ", thumbnail_url: "https://p16-sign-va.tiktokcdn.com/cover.jpeg")
    no_caption = RecipeImporter.new(url).import
    assert_not no_caption.success?
    assert_equal :tiktok_no_caption, no_caption.error_code

    stub_tiktok_oembed(url, body: "{not-json")
    invalid_json = RecipeImporter.new(url).import
    assert_not invalid_json.success?
    assert_equal :tiktok_invalid_response, invalid_json.error_code
  end

  private

  def stub_tiktok_oembed(url, title: nil, thumbnail_url: nil, status: 200, body: nil, content_type: "application/json")
    response_body = body.nil? ? { title:, thumbnail_url: }.compact.to_json : body
    stub_request(:get, "https://www.tiktok.com/oembed")
      .with(query: { "url" => url })
      .to_return(status:, body: response_body, headers: { "Content-Type" => content_type })
  end
end
