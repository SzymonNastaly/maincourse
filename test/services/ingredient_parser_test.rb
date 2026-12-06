require "test_helper"

class IngredientParserTest < ActiveSupport::TestCase
  test "returns empty array for empty input" do
    assert_equal [], IngredientParser.call([])
  end

  test "returns empty array for blank-only input" do
    assert_equal [], IngredientParser.call([ "", "  ", nil ])
  end

  test "parses ingredients aligning by raw" do
    stub_ingredient_parse_response([
      {
        "raw" => "2 cups flour", "name" => "flour", "amount" => 2, "unit" => "cup",
        "canonical_name" => "flour", "canonical_unit" => "cup", "category" => "pantry"
      },
      {
        "raw" => "1 tsp salt", "name" => "salt", "amount" => 1, "unit" => "tsp",
        "canonical_name" => "salt", "canonical_unit" => "teaspoon", "category" => "oils_spices_condiments"
      }
    ])

    result = IngredientParser.call([ "2 cups flour", "1 tsp salt" ])

    assert_equal 2, result.length
    assert_equal "flour", result[0][:name]
    assert_equal 2, result[0][:amount]
    assert_equal "cup", result[0][:unit]
    assert_equal "2 cups flour", result[0][:raw]
    assert_equal "flour", result[0][:canonical_name]
    assert_equal "cup", result[0][:canonical_unit]
    assert_equal "pantry", result[0][:category]
    assert_equal Llm::IngredientInstructions::VERSION, result[0][:enrichment_version]
    assert_equal "salt", result[1][:name]
  end

  test "keeps parsed fields but does not complete enrichment without a canonical name" do
    stub_ingredient_parse_response([
      {
        "raw" => "2 splashes oil", "name" => "oil", "amount" => 2, "unit" => "splashes",
        "canonical_unit" => "splash", "category" => "unknown aisle"
      }
    ])

    result = IngredientParser.call([ "2 splashes oil" ]).sole

    assert_equal 2, result[:amount]
    assert_nil result[:canonical_unit]
    assert_equal "other", result[:category]
    assert_nil result[:enrichment_version]
  end

  test "keeps invalid canonical names eligible for retry" do
    stub_ingredient_parse_response([
      {
        "raw" => "2 EL Olivenöl", "name" => "Olivenöl", "amount" => 2, "unit" => "EL",
        "canonical_name" => "olive_oil", "canonical_unit" => "tablespoon", "category" => "oils_spices_condiments"
      }
    ])

    result = IngredientParser.call([ "2 EL Olivenöl" ]).sole

    assert_nil result[:canonical_name]
    assert_nil result[:enrichment_version]
  end

  test "uses the shared ingredient instructions" do
    stub_ingredient_parse_response([
      { "raw" => "salt", "name" => "salt", "canonical_name" => "salt", "category" => "oils_spices_condiments" }
    ])

    IngredientParser.call([ "salt" ])

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      JSON.parse(req.body).dig("messages", -1, "content").include?(Llm::IngredientInstructions.prompt)
    end
  end

  test "preserves input order even when LLM reorders" do
    stub_ingredient_parse_response([
      { "raw" => "1 tsp salt", "name" => "salt" },
      { "raw" => "2 cups flour", "name" => "flour" }
    ])

    result = IngredientParser.call([ "2 cups flour", "1 tsp salt" ])

    assert_equal [ "2 cups flour", "1 tsp salt" ], result.map { |h| h[:raw] }
    assert_equal [ "flour", "salt" ], result.map { |h| h[:name] }
  end

  test "routes Claude Haiku through providers that support structured output" do
    stub_ingredient_parse_response([ { "raw" => "salt", "name" => "salt" } ])

    IngredientParser.call([ "salt" ])

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      body = JSON.parse(req.body)
      body["model"] == "anthropic/claude-haiku-5.5" &&
        body.dig("provider", "only") == [ "anthropic", "google-vertex/global", "azure/global" ]
    end
  end

  test "falls back to raw=name on missing entries" do
    stub_ingredient_parse_response([
      { "raw" => "2 cups flour", "name" => "flour", "amount" => 2 }
    ])

    result = IngredientParser.call([ "2 cups flour", "1 tsp salt" ])

    assert_equal "flour", result[0][:name]
    assert_equal "1 tsp salt", result[1][:raw]
    assert_equal "1 tsp salt", result[1][:name]
    assert_nil result[1][:amount]
  end

  test "falls back on LLM timeout" do
    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
      .to_raise(Faraday::TimeoutError.new("timeout"))

    result = IngredientParser.call([ "1 cup flour" ])

    assert_equal 1, result.length
    assert_equal "1 cup flour", result[0][:name]
    assert_equal "1 cup flour", result[0][:raw]
  end

  test "falls back on API error" do
    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
      .to_return(status: 500, body: "{}")

    result = IngredientParser.call([ "salt" ])

    assert_equal [ { name: "salt", raw: "salt" } ], result
  end

  test "configures explicit RubyLLM timeout and retry budgets" do
    assert_equal 30, RubyLLM.config.request_timeout
    assert_equal 1, RubyLLM.config.max_retries
    assert_operator RubyLLM.config.retry_max_interval, :<=, 5
  end

  test "truncates overly long lines in the prompt while preserving original raw alignment" do
    long_line = "2 cups flour " + ("x" * 400)
    expected_prompt_line = long_line[0, IngredientParser::MAX_LINE_LENGTH].strip

    stub_ingredient_parse_response([
      {
        "raw" => expected_prompt_line, "name" => "flour", "amount" => 2, "unit" => "cup",
        "canonical_name" => "flour", "canonical_unit" => "cup", "category" => "pantry"
      }
    ])

    result = IngredientParser.call([ long_line ]).sole

    assert_equal long_line, result[:raw]
    assert_equal "flour", result[:name]
    assert_equal "pantry", result[:category]
    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      content = JSON.parse(req.body).dig("messages", -1, "content")
      content.include?(expected_prompt_line) && !content.include?(long_line)
    end
  end

  test "caps items sent to the LLM at MAX_ITEMS and falls back for overflow" do
    total = IngredientParser::MAX_ITEMS + 5
    inputs = (1..total).map { |i| "item #{i}" }

    stub_ingredient_parse_response(
      inputs.first(IngredientParser::MAX_ITEMS).map do |raw|
        { "raw" => raw, "name" => "parsed #{raw}", "canonical_name" => "salt", "category" => "pantry" }
      end
    )

    result = IngredientParser.call(inputs)

    assert_equal total, result.length
    assert_equal "parsed item 1", result.first[:name]
    assert_equal "parsed item #{IngredientParser::MAX_ITEMS}", result[IngredientParser::MAX_ITEMS - 1][:name]
    assert_equal({ name: "item #{IngredientParser::MAX_ITEMS + 1}", raw: "item #{IngredientParser::MAX_ITEMS + 1}" }, result[IngredientParser::MAX_ITEMS])
    assert_equal({ name: "item #{total}", raw: "item #{total}" }, result.last)

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      content = JSON.parse(req.body).dig("messages", -1, "content")
      content.include?("item #{IngredientParser::MAX_ITEMS}\n") &&
        !content.include?("item #{IngredientParser::MAX_ITEMS + 1}")
    end
  end

  test "caps total prompt characters at MAX_TOTAL_CHARS and falls back for overflow" do
    inputs = (1..80).map { |i| format("item-%03d ", i) + ("a" * 240) }
    stub_ingredient_parse_response([
      { "raw" => inputs.first, "name" => "first", "canonical_name" => "salt", "category" => "pantry" }
    ])

    result = IngredientParser.call(inputs)

    assert_equal 80, result.length
    assert_equal "first", result.first[:name]
    assert_equal({ name: inputs.last, raw: inputs.last }, result.last)

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) do |req|
      content = JSON.parse(req.body).dig("messages", -1, "content")
      lines_section = content[/Lines:\n---\n(.*)\n---/m, 1]
      lines_section.length <= IngredientParser::MAX_TOTAL_CHARS && !lines_section.include?(inputs.last)
    end
  end

  test "truncates oversized error messages when logging failures" do
    huge_message = "boom " + ("z" * 1_000)
    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT).to_raise(Faraday::TimeoutError.new(huge_message))

    logged = []
    Rails.logger.stub(:warn, ->(msg) { logged << msg }) do
      IngredientParser.call([ "salt" ])
    end

    assert_equal 1, logged.size
    assert_operator logged.first.length, :<, 300
  end

  private

  def stub_ingredient_parse_response(parsed_ingredients)
    content = { "ingredients" => parsed_ingredients }
    stub_openrouter_api(response_body: build_openrouter_response(content))
  end
end
