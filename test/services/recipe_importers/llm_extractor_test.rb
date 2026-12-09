require "test_helper"

module RecipeImporters
  class LlmExtractorTest < ActiveSupport::TestCase
    test "delegates cleaned HTML content to RecipeLlmService with source_url" do
      html = "<html><body><div>Chocolate Cake Recipe. Ingredients: 2 cups flour.</div></body></html>"
      stub_llm_response(
        name: "Chocolate Cake",
        ingredients: [ "2 cups flour" ],
        instructions: [ "Mix and bake" ],
        prep_time: 15,
        cook_time: 30,
        servings: 8,
        notes: "Family recipe"
      )

      result = LlmExtractor.new(html, "https://example.com/recipe").extract

      assert result.success?
      assert_equal "Chocolate Cake", result.recipe_attributes[:name]
      assert_equal [ "2 cups flour" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
      assert_equal [ "Mix and bake" ], result.recipe_attributes[:instructions]
      assert_equal "https://example.com/recipe", result.recipe_attributes[:source_url]
    end

    test "strips non-content HTML tags and normalizes whitespace before calling LLM" do
      html = <<~HTML
        <html>
        <head><style>body { color: red; }</style></head>
        <body>
          <script>alert('evil');</script>
          <nav><a href="/">Home</a><a href="/about">About</a></nav>
          <header>Site Header</header>
          <main>
            <h1>Great    Recipe</h1>
            <p>Lots     of
            whitespace   here</p>
          </main>
          <footer>Copyright 2024</footer>
          <aside>Advertisement</aside>
        </body>
        </html>
      HTML

      stub_llm_response(name: "Great Recipe", ingredients: [], instructions: [ "Cook" ])

      LlmExtractor.new(html, "https://example.com/recipe").extract

      assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
        prompt = JSON.parse(req.body).dig("messages", -1, "content")
        prompt.include?("Great Recipe") &&
          !prompt.include?("Great    Recipe") &&
          !prompt.include?("alert") &&
          !prompt.include?("color: red") &&
          !prompt.include?("About") &&
          !prompt.include?("Site Header") &&
          !prompt.include?("Copyright") &&
          !prompt.include?("Advertisement")
      end
    end

    test "returns failure when HTML has no extractable content after cleaning" do
      html = "<html><head><script>only script</script></head><body></body></html>"

      result = LlmExtractor.new(html, "https://example.com/empty").extract

      assert_not result.success?
      assert_equal :extraction_failed, result.error_code
      assert_match(/could not extract text/i, result.error)
    end
  end
end
