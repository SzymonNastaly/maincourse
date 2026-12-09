require "test_helper"

class RecipeImageLlmServiceTest < ActiveSupport::TestCase
  setup do
    @image_path = Rails.root.join("test/fixtures/files/test_image.png").to_s
  end

  test "extracts recipe from image" do
    stub_llm_response(
      name: "Photo Recipe",
      ingredients: [ "2 eggs" ],
      instructions: [ "Cook" ],
      prep_time: 5,
      cook_time: 10,
      servings: 2,
      notes: "Looks good"
    )

    result = RecipeImageLlmService.new(@image_path).extract

    assert result.success?
    assert_equal "Photo Recipe", result.recipe_attributes[:name]
    assert_equal [ "2 eggs" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
    assert_equal [ "Cook" ], result.recipe_attributes[:instructions]
    assert_equal 5, result.recipe_attributes[:prep_time]
    assert_equal 10, result.recipe_attributes[:cook_time]
    assert_equal 2, result.recipe_attributes[:servings]
    assert_equal "Looks good", result.recipe_attributes[:notes]
  end

  test "returns failure when image path is blank" do
    result = RecipeImageLlmService.new("").extract

    assert_not result.success?
    assert_equal :extraction_failed, result.error_code
    assert_match(/no image provided/i, result.error)
  end

  test "handles LLM API timeout" do
    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
      .to_raise(Faraday::TimeoutError.new("execution expired"))

    result = RecipeImageLlmService.new(@image_path).extract

    assert_not result.success?
    assert_equal :llm_timeout, result.error_code
    assert_match(/timed out/i, result.error)
  end
end
