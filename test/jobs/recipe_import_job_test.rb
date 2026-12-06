require "test_helper"

class RecipeImportJobTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @recipe = recipes(:one)
    @recipe.update!(import_status: :pending, name: "Placeholder")
  end

  test "updates recipe with extracted data on success" do
    html = <<~HTML
      <html>
      <head>
        <script type="application/ld+json">
          {
            "@type": "Recipe",
            "name": "Imported Recipe",
            "recipeIngredient": ["2 cups flour", "1 egg"],
            "recipeInstructions": ["Mix ingredients", "Bake at 350F"],
            "prepTime": "PT15M",
            "cookTime": "PT30M",
            "recipeYield": "4 servings"
          }
        </script>
      </head>
      </html>
    HTML

    stub_request(:get, "https://example.com/recipe")
      .to_return(status: 200, body: html, headers: { "Content-Type" => "text/html" })

    RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Imported Recipe", @recipe.name
    assert_equal [ "2 cups flour", "1 egg" ], @recipe.ingredients.map(&:raw)
    assert_equal [ "Mix ingredients", "Bake at 350F" ], @recipe.instructions
    assert_equal 15, @recipe.prep_time
    assert_equal 30, @recipe.cook_time
    assert_equal 4, @recipe.servings
    assert_equal "https://example.com/recipe", @recipe.source_url
  end

  test "marks recipe as failed when import fails" do
    stub_request(:get, "https://example.com/recipe")
      .to_return(status: 404, headers: { "Content-Type" => "text/html" })

    RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_not_nil @recipe.error_message
    assert_equal "Import from example.com failed.", @recipe.error_message
  end

  test "attaches cover image from instagram import" do
    url = "https://www.instagram.com/p/DRUf_pBiPdh/"
    page = <<~HTML
      <html><head>
        <meta property="og:description" content="Test Recipe. Ingredients: 1 cup flour. Instructions: Mix" />
        <meta property="og:image" content="https://example.com/cover.jpg" />
      </head><body></body></html>
    HTML
    stub_request(:get, url).to_return(status: 200, body: page, headers: { "Content-Type" => "text/html" })

    stub_request(:get, "https://example.com/cover.jpg")
      .to_return(status: 200, body: sample_png_bytes, headers: { "Content-Type" => "image/png" })

    stub_llm_response(name: "Test Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ])

    RecipeImportJob.perform_now(@user.id, @recipe.id, url)

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Test Recipe", @recipe.name
    assert @recipe.cover_image.attached?
  end

  test "marks recipe as failed when no recipe data found" do
    html = "<html><body><h1>Just a regular page</h1></body></html>"

    stub_request(:get, "https://example.com/page")
      .to_return(status: 200, body: html, headers: { "Content-Type" => "text/html" })

    stub_llm_no_recipe_found

    RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/page")

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_not_nil @recipe.error_message
    assert_equal "Import from example.com failed.", @recipe.error_message
  end

  test "skips cover image download when cover_image_url points to private host" do
    result = RecipeImporter::Result.new(
      success?: true,
      recipe_attributes: { name: "Imported Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ] },
      cover_image_url: "http://127.0.0.1/cover.jpg",
      error: nil,
      error_code: nil
    )
    importer = Minitest::Mock.new
    importer.expect(:import, result)

    RecipeImporter.stub(:new, importer) do
      RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")
    end

    importer.verify
    assert_not_requested(:get, "http://127.0.0.1/cover.jpg")

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Imported Recipe", @recipe.name
    assert_not @recipe.cover_image.attached?
  end

  test "does nothing when recipe no longer exists" do
    deleted_id = @recipe.id
    @recipe.meal_plan_entries.destroy_all
    @recipe.destroy!

    assert_nothing_raised do
      RecipeImportJob.perform_now(@user.id, deleted_id, "https://example.com/recipe")
    end
  end

  test "does nothing when user no longer exists" do
    deleted_user_id = @user.id
    @user.destroy

    assert_nothing_raised do
      RecipeImportJob.perform_now(deleted_user_id, @recipe.id, "https://example.com/recipe")
    end
  end

  test "marks recipe as failed on unexpected error and re-raises" do
    stub_request(:get, "https://example.com/recipe")
      .to_raise(StandardError.new("Unexpected"))

    assert_raises(StandardError) do
      RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")
    end

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_not_nil @recipe.error_message
    assert_includes @recipe.error_message, "example.com"
  end

  test "disables ActiveJob argument logging" do
    assert_not RecipeImportJob.log_arguments
  end

  test "strips query string from source_url when logging import failure" do
    secret_url = "https://example.com/recipe?token=super-secret-value#frag"
    stub_request(:get, "https://example.com/recipe?token=super-secret-value")
      .to_return(status: 404, headers: { "Content-Type" => "text/html" })

    logged = StringIO.new
    original_logger = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(logged)
    begin
      RecipeImportJob.perform_now(@user.id, @recipe.id, secret_url)
    ensure
      Rails.logger = original_logger
    end

    assert_not_includes logged.string, "super-secret-value"
    assert_includes logged.string, "https://example.com/recipe"
  end

  test "rejects cover image whose magic bytes are not an allowed raster format" do
    svg_payload = '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>'
    result = RecipeImporter::Result.new(
      success?: true,
      recipe_attributes: { name: "Imported Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ] },
      cover_image_url: "https://example.com/spoofed.jpg",
      error: nil,
      error_code: nil
    )
    importer = Minitest::Mock.new
    importer.expect(:import, result)

    stub_request(:get, "https://example.com/spoofed.jpg")
      .to_return(status: 200, body: svg_payload, headers: { "Content-Type" => "image/jpeg" })

    RecipeImporter.stub(:new, importer) do
      RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")
    end

    importer.verify
    assert_not @recipe.reload.cover_image.attached?
  end

  test "skips cover image that redirects to a private address" do
    result = RecipeImporter::Result.new(
      success?: true,
      recipe_attributes: { name: "Imported Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ] },
      cover_image_url: "https://example.com/redirect-cover.jpg",
      error: nil,
      error_code: nil
    )
    importer = Minitest::Mock.new
    importer.expect(:import, result)

    stub_request(:get, "https://example.com/redirect-cover.jpg")
      .to_return(status: 302, headers: { "Location" => "http://169.254.169.254/latest/meta-data/" })
    internal = stub_request(:get, "http://169.254.169.254/latest/meta-data/")
      .to_return(status: 200, body: sample_png_bytes, headers: { "Content-Type" => "image/png" })

    RecipeImporter.stub(:new, importer) do
      RecipeImportJob.perform_now(@user.id, @recipe.id, "https://example.com/recipe")
    end

    importer.verify
    assert_not_requested internal
    assert_not @recipe.reload.cover_image.attached?
  end

  private

  def sample_png_bytes
    File.binread(Rails.root.join("test/fixtures/files/test_image.png"))
  end
end
