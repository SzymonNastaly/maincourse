require "test_helper"

class Recipes::ImportTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  URL = "https://example.com/recipe"

  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
  end

  test "creates a pending placeholder and enqueues the import" do
    recipe = Recipes::Import.start(user: @user, cookbook: @cookbook, url: " #{URL} ")

    assert_equal [ "Importing…", URL, "pending" ], [ recipe.name, recipe.source_url, recipe.import_status ]
    assert_enqueued_with(job: RecipeImportJob, args: [ @user.id, recipe.id, URL ])
  end

  test "a pending duplicate URL returns the same recipe and enqueues one job" do
    first = Recipes::Import.start(user: @user, cookbook: @cookbook, url: URL)
    second = Recipes::Import.start(user: @user, cookbook: @cookbook, url: URL)

    assert_equal first, second
    assert_equal 1, enqueued_jobs.count { |job| job["job_class"] == "RecipeImportJob" }
  end

  test "a duplicate is returned even at the limit" do
    first = Recipes::Import.start(user: @user, cookbook: @cookbook, url: URL)
    (User::FREE_MONTHLY_IMPORT_LIMIT - @user.monthly_import_count).times do
      @user.recipe_import_events.create!(source_type: "url")
    end

    assert_equal first, Recipes::Import.start(user: @user, cookbook: @cookbook, url: URL)
    assert_raises(ImportLimitable::LimitReached) do
      Recipes::Import.start(user: @user, cookbook: @cookbook, url: "https://example.com/other")
    end
  end

  test "rejects an unsafe URL with the validator's message" do
    error = assert_raises(Recipes::Import::InvalidUrl) do
      Recipes::Import.start(user: @user, cookbook: @cookbook, url: "http://127.0.0.1/recipe")
    end

    assert_equal "URLs pointing to private or internal addresses are not allowed", error.message
  end
end
