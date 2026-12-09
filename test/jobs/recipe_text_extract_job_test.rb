require "test_helper"

class RecipeTextExtractJobTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @recipe = recipes(:one)
    @recipe.update!(import_status: :pending, name: "Importing...", source_url: nil)
  end

  test "updates recipe with extracted data, queues timer parse, and leaves source_url nil on success" do
    text = "Chocolate Cake\n\nIngredients:\n- 2 cups flour\n- 1 cup sugar\n\nInstructions:\n1. Mix dry ingredients\n2. Bake at 350F"

    stub_llm_response(
      name: "Chocolate Cake",
      ingredients: [ "2 cups flour", "1 cup sugar" ],
      instructions: [ "Mix dry ingredients", "Bake at 350F" ],
      prep_time: 15,
      cook_time: 30,
      servings: 8,
      notes: "A delicious family recipe"
    )

    assert_enqueued_with(job: ParseInstructionTimersJob, args: [ @recipe.id ]) do
      RecipeTextExtractJob.perform_now(@user.id, @recipe.id, text)
    end

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Chocolate Cake", @recipe.name
    assert_equal [ "2 cups flour", "1 cup sugar" ], @recipe.ingredients.map(&:raw)
    assert_equal [ "Mix dry ingredients", "Bake at 350F" ], @recipe.instructions
    assert_equal 15, @recipe.prep_time
    assert_equal 30, @recipe.cook_time
    assert_equal 8, @recipe.servings
    assert_equal "A delicious family recipe", @recipe.notes
    assert_nil @recipe.source_url
  end

  test "marks recipe as failed when extraction fails" do
    stub_llm_no_recipe_found

    RecipeTextExtractJob.perform_now(@user.id, @recipe.id, "random text with no recipe")

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_equal "Import failed.", @recipe.error_message
  end

  test "marks recipe as failed on unexpected error and re-raises" do
    mock_service = Minitest::Mock.new
    mock_service.expect(:extract, nil) { raise StandardError.new("Unexpected") }

    RecipeLlmService.stub(:new, mock_service) do
      assert_raises(StandardError) do
        RecipeTextExtractJob.perform_now(@user.id, @recipe.id, "Some text")
      end
    end

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_equal "Import failed.", @recipe.error_message
  end
end
