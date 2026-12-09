require "test_helper"

class IngredientParserTest < ActiveSupport::TestCase
  test "short-circuits empty and blank-only input" do
    assert_equal [], IngredientParser.call([])
    assert_equal [], IngredientParser.call([ "", "  ", nil ])
    assert_not_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
  end

  test "parses ingredients aligning by raw with canonical version" do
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

  test "leaves missing or invalid canonical metadata unversioned" do
    stub_ingredient_parse_response([
      {
        "raw" => "2 splashes oil", "name" => "oil", "amount" => 2, "unit" => "splashes",
        "canonical_unit" => "splash", "category" => "unknown aisle"
      },
      {
        "raw" => "2 EL Olivenöl", "name" => "Olivenöl", "amount" => 2, "unit" => "EL",
        "canonical_name" => "olive_oil", "canonical_unit" => "tablespoon", "category" => "oils_spices_condiments"
      }
    ])

    missing_canonical, invalid_canonical = IngredientParser.call([ "2 splashes oil", "2 EL Olivenöl" ])

    assert_equal 2, missing_canonical[:amount]
    assert_nil missing_canonical[:canonical_unit]
    assert_equal "other", missing_canonical[:category]
    assert_nil missing_canonical[:enrichment_version]

    assert_nil invalid_canonical[:canonical_name]
    assert_nil invalid_canonical[:enrichment_version]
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

  test "falls back to raw=name on missing entries and timeout" do
    stub_ingredient_parse_response([ { "raw" => "2 cups flour", "name" => "flour", "amount" => 2 } ])
    partial = IngredientParser.call([ "2 cups flour", "1 tsp salt" ])

    assert_equal "flour", partial[0][:name]
    assert_equal({ name: "1 tsp salt", raw: "1 tsp salt" }, partial[1])

    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT).to_raise(Faraday::TimeoutError.new("timeout"))
    timed_out = IngredientParser.call([ "1 cup flour" ])

    assert_equal [ { name: "1 cup flour", raw: "1 cup flour" } ], timed_out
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

  private

  def stub_ingredient_parse_response(parsed_ingredients)
    stub_openrouter_api(response_body: build_openrouter_response({ "ingredients" => parsed_ingredients }))
  end
end
