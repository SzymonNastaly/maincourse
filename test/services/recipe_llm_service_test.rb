require "test_helper"

class RecipeLlmServiceTest < ActiveSupport::TestCase
  test "extracts recipe from webpage and raw_text inputs" do
    stub_llm_response(
      name: "Chocolate Cake",
      ingredients: [ "2 cups flour", "1 cup sugar" ],
      instructions: [ "Mix ingredients", "Bake at 350°F for 30 minutes" ],
      prep_time: 15,
      cook_time: 30,
      servings: 8,
      notes: "A delicious family recipe"
    )

    webpage = RecipeLlmService.new("Chocolate Cake Recipe.", prompt_type: :webpage, source_url: "https://example.com/recipe").extract

    assert webpage.success?
    assert_equal "Chocolate Cake", webpage.recipe_attributes[:name]
    assert_equal [ "2 cups flour", "1 cup sugar" ], webpage.recipe_attributes[:ingredients].map { |i| i[:raw] }
    assert_equal [ "Mix ingredients", "Bake at 350°F for 30 minutes" ], webpage.recipe_attributes[:instructions]
    assert_equal 15, webpage.recipe_attributes[:prep_time]
    assert_equal 30, webpage.recipe_attributes[:cook_time]
    assert_equal 8, webpage.recipe_attributes[:servings]
    assert_equal "A delicious family recipe", webpage.recipe_attributes[:notes]
    assert_equal "https://example.com/recipe", webpage.recipe_attributes[:source_url]

    stub_llm_response(name: "Apple Pie", ingredients: [ "6 apples" ], instructions: [ "Bake" ])
    raw = RecipeLlmService.new("Apple Pie\n- 6 apples\n1. Bake", prompt_type: :raw_text).extract

    assert raw.success?
    assert_equal "Apple Pie", raw.recipe_attributes[:name]
    assert_not raw.recipe_attributes.key?(:source_url)
  end

  test "versions valid canonical ingredient metadata and leaves invalid canonical metadata unversioned" do
    stub_llm_response(
      name: "Pasta",
      ingredients: [
        {
          raw: "2 EL Olivenöl",
          name: "Olivenöl",
          amount: 2,
          unit: "el",
          canonical_name: "olive oil",
          canonical_unit: "tablespoon",
          category: "oils_spices_condiments"
        },
        {
          raw: "1 Prise Salz",
          name: "Salz",
          canonical_name: "sea_salt",
          category: "oils_spices_condiments"
        }
      ],
      instructions: [ "Cook" ]
    )

    valid, invalid = RecipeLlmService.new("Pasta recipe").extract.recipe_attributes[:ingredients]

    assert_equal "olive oil", valid[:canonical_name]
    assert_equal "tablespoon", valid[:canonical_unit]
    assert_equal "oils_spices_condiments", valid[:category]
    assert_equal Llm::IngredientInstructions::VERSION, valid[:enrichment_version]

    assert_nil invalid[:canonical_name]
    assert_nil invalid[:enrichment_version]
  end

  test "routes Claude Haiku through providers that support structured output" do
    stub_llm_response(name: "Test Recipe", ingredients: [], instructions: [ "Mix" ])

    RecipeLlmService.new("Some text").extract

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      body = JSON.parse(req.body)
      body["model"] == "anthropic/claude-haiku-5.5" &&
        body.dig("provider", "only") == [ "anthropic", "google-vertex/global", "azure/global" ]
    end
  end

  test "enforces recipe completeness rules" do
    stub_llm_response(name: "", ingredients: [], instructions: [])
    empty_name = RecipeLlmService.new("Random content").extract
    assert_not empty_name.success?
    assert_equal :not_a_recipe, empty_name.error_code
    assert_equal "Could not identify recipe name", empty_name.error

    stub_llm_response(name: "Ragù alla Bolognese", ingredients: [], instructions: [])
    name_only = RecipeLlmService.new("Ragù alla Bolognese. Recipe in comments", prompt_type: :raw_text).extract
    assert_not name_only.success?
    assert_equal :not_a_recipe, name_only.error_code
    assert_equal "Found no ingredients or instructions", name_only.error

    stub_llm_response(name: "Bolognese Sauce", ingredients: [], instructions: [ "Sauté the onion" ])
    steps_only = RecipeLlmService.new("1. Sauté the onion", prompt_type: :raw_text).extract
    assert steps_only.success?
    assert_equal [ "Sauté the onion" ], steps_only.recipe_attributes[:instructions]
  end

  test "maps blank input, nil content, timeouts, API errors, and invalid JSON" do
    blank = RecipeLlmService.new("").extract
    assert_not blank.success?
    assert_equal :extraction_failed, blank.error_code
    assert_match(/no text content/i, blank.error)

    stub_openrouter_api(response_body: { "choices" => [ { "message" => { "content" => nil } } ] })
    nil_content = RecipeLlmService.new("Some content").extract
    assert_not nil_content.success?
    assert_equal :extraction_failed, nil_content.error_code

    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT).to_raise(Faraday::TimeoutError.new("execution expired"))
    timed_out = RecipeLlmService.new("Recipe content").extract
    assert_not timed_out.success?
    assert_equal :llm_timeout, timed_out.error_code
    assert_match(/timed out/i, timed_out.error)

    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
      .to_return(status: 401, body: { error: { message: "Invalid API key" } }.to_json)
    api_error = RecipeLlmService.new("Recipe content").extract
    assert_not api_error.success?
    assert_equal :llm_error, api_error.error_code
    assert_match(/api error/i, api_error.error)

    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT).to_return(status: 200, body: "not valid json at all")
    bad_json = RecipeLlmService.new("Recipe content").extract
    assert_not bad_json.success?
    assert_equal :extraction_failed, bad_json.error_code
  end

  test "truncates text to MAX_TEXT_LENGTH" do
    long_content = "Recipe content. " * 2000
    stub_llm_response(name: "Long Recipe", ingredients: [], instructions: [ "Cook" ])

    RecipeLlmService.new(long_content).extract

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      prompt = JSON.parse(req.body).dig("messages", -1, "content")
      prompt.length < 20_000
    end
  end

  test "normalizes whitespace, blank notes, and malformed ingredient arrays" do
    stub_llm_response(
      name: "Whitespace Recipe",
      ingredients: [ "  flour  ", "\nsugar\n", "  " ],
      instructions: [ "  Step 1  ", "" ],
      notes: "  Some notes  "
    )
    cleaned = RecipeLlmService.new("Recipe").extract

    assert cleaned.success?
    assert_equal [ "flour", "sugar" ], cleaned.recipe_attributes[:ingredients].map { |i| i[:raw] }
    assert_equal [ "Step 1" ], cleaned.recipe_attributes[:instructions]
    assert_equal "Some notes", cleaned.recipe_attributes[:notes]

    stub_llm_response(name: "Malformed", ingredients: "not an array", instructions: [ "Step 1" ], notes: "   ")
    malformed = RecipeLlmService.new("Recipe").extract

    assert malformed.success?
    assert_equal [], malformed.recipe_attributes[:ingredients]
    assert_nil malformed.recipe_attributes[:notes]
  end
end
