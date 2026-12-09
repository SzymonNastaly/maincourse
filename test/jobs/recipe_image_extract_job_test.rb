require "test_helper"

class RecipeImageExtractJobTest < ActiveSupport::TestCase
  include ActionDispatch::TestProcess

  setup do
    @user = users(:one)
    @recipe = recipes(:one)
    @recipe.update!(import_status: :pending, name: "Importing...")
    @recipe.import_image.attach(
      fixture_file_upload("test/fixtures/files/test_image.png", "image/png")
    )
  end

  test "updates recipe with extracted data and purges import_image on success" do
    stub_llm_response(
      name: "Image Recipe",
      ingredients: [ "1 cup flour" ],
      instructions: [ "Mix and bake" ],
      prep_time: 10,
      cook_time: 20,
      servings: 4,
      notes: "From photo"
    )

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      RecipeImageExtractJob.perform_now(@user.id, @recipe.id)
    end

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Image Recipe", @recipe.name
    assert_equal [ "1 cup flour" ], @recipe.ingredients.map(&:raw)
    assert_equal [ "Mix and bake" ], @recipe.instructions
    assert_equal 10, @recipe.prep_time
    assert_equal 20, @recipe.cook_time
    assert_equal 4, @recipe.servings
    assert_equal "From photo", @recipe.notes
  end

  test "marks a photo with no recipe text as not a recipe and purges import_image" do
    stub_llm_no_recipe_found

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      RecipeImageExtractJob.perform_now(@user.id, @recipe.id)
    end

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_equal RecipeImageExtractJob::NO_RECIPE_IN_PHOTO_MESSAGE, @recipe.error_message
    assert_equal "no_recipe_in_photo", @recipe.import_error_code
  end

  test "marks recipe as failed and purges import_image when LLM times out" do
    stub_request(:post, LlmStubHelper::OPENROUTER_ENDPOINT)
      .to_raise(Faraday::TimeoutError.new("execution expired"))

    assert_enqueued_with(job: ActiveStorage::PurgeJob) do
      RecipeImageExtractJob.perform_now(@user.id, @recipe.id)
    end

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_equal "Import failed.", @recipe.error_message
    assert_equal "import_failed", @recipe.import_error_code
  end

  test "does not purge import_image when an unhandled exception is raised for retry" do
    failing_service = Object.new
    def failing_service.extract = raise(StandardError, "transient crash")

    RecipeImageLlmService.stub(:new, ->(*_args) { failing_service }) do
      assert_no_enqueued_jobs(only: ActiveStorage::PurgeJob) do
        assert_raises(StandardError) do
          RecipeImageExtractJob.perform_now(@user.id, @recipe.id)
        end
      end
    end

    assert @recipe.reload.import_image.attached?
  end
end
