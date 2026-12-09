require "test_helper"

class RecipeContentImportJobTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @recipe = recipes(:one)
    @recipe.update!(import_status: :pending, name: "Placeholder")
  end

  test "falls back from og:image to DOM cover image candidates, skipping failing ones" do
    og_image_url = "https://example.com/og-missing.jpg"
    bad_dom_url = "https://example.com/dom-missing.jpg"
    good_dom_url = "https://example.com/dom-cover.jpg"
    result = success_result(cover_image_url: nil)
    job = RecipeContentImportJob.new

    stub_request(:get, og_image_url).to_return(status: 404)
    stub_request(:get, bad_dom_url).to_return(status: 404)
    stub_request(:get, good_dom_url)
      .to_return(status: 200, body: sample_png_bytes, headers: { "Content-Type" => "image/png" })

    job.stub(:extract_from_content, result) do
      job.perform(
        @user.id,
        @recipe.id,
        "https://example.com/recipe",
        [ "{\"@type\":\"Recipe\"}" ],
        "<body>Recipe</body>",
        { "og:image" => og_image_url },
        [ bad_dom_url, good_dom_url ]
      )
    end

    assert_requested(:get, og_image_url, times: 1)
    assert_requested(:get, bad_dom_url, times: 1)
    assert_requested(:get, good_dom_url, times: 1)

    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert @recipe.cover_image.attached?
  end

  test "caps cover image download attempts to 3 candidates" do
    candidates = (1..5).map { |i| "https://example.com/candidate-#{i}.jpg" }
    candidates.each do |url|
      stub_request(:get, url).to_return(status: 404, body: "", headers: { "Content-Type" => "text/plain" })
    end

    result = success_result(cover_image_url: nil)
    job = RecipeContentImportJob.new

    job.stub(:extract_from_content, result) do
      job.perform(@user.id, @recipe.id, "https://example.com/recipe", [ "{\"@type\":\"Recipe\"}" ], "<body>Recipe</body>", {}, candidates)
    end

    assert_requested(:get, candidates[0], times: 1)
    assert_requested(:get, candidates[1], times: 1)
    assert_requested(:get, candidates[2], times: 1)
    assert_not_requested(:get, candidates[3])
    assert_not_requested(:get, candidates[4])
  end

  test "instagram import uses the og:description the client sent as the caption" do
    url = "https://www.instagram.com/reel/DRUf_pBiPdh/"
    og_image_url = "https://scontent.cdninstagram.com/cover.jpg"
    description = "26K likes, 272 comments - chef on November 21, 2025: \"Garlic pasta. 200g spaghetti, 2 cloves garlic\""
    stub_llm_response(name: "Garlic Pasta", ingredients: [ "200g spaghetti", "2 cloves garlic" ], instructions: [ "Boil" ])
    stub_request(:get, og_image_url)
      .to_return(status: 200, body: sample_png_bytes, headers: { "Content-Type" => "image/png" })

    RecipeContentImportJob.new.perform(
      @user.id, @recipe.id, url, [], "", { "og:description" => description, "og:image" => og_image_url }
    )

    assert_not_requested(:get, url)
    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) { |request| request.body.include?("Garlic pasta. 200g spaghetti, 2 cloves garlic") }
    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Garlic Pasta", @recipe.name
    assert @recipe.cover_image.attached?
  end

  test "instagram import fetches the page caption itself when no og:description is sent" do
    url = "https://www.instagram.com/p/DRUf_pBiPdh/"
    page = %(<html><head><meta property="og:description" content="Server caption: lentil soup" /></head><body></body></html>)
    stub_request(:get, url).to_return(status: 200, body: page, headers: { "Content-Type" => "text/html" })
    stub_llm_response(name: "Lentil Soup", ingredients: [ "1 cup lentils" ], instructions: [ "Simmer" ])

    RecipeContentImportJob.new.perform(@user.id, @recipe.id, url, [], "", {})

    assert_requested(:post, LlmStubHelper::OPENROUTER_ENDPOINT) { |request| request.body.include?("Server caption: lentil soup") }
    @recipe.reload
    assert_equal :completed, @recipe.import_status.to_sym
    assert_equal "Lentil Soup", @recipe.name
  end

  test "marks recipe as failed when extraction fails" do
    result = RecipeImporter::Result.new(
      success?: false,
      recipe_attributes: {},
      cover_image_url: nil,
      error: "No recipe found",
      error_code: :no_recipe_found
    )
    job = RecipeContentImportJob.new

    job.stub(:extract_from_content, result) do
      job.perform(@user.id, @recipe.id, "https://example.com/recipe", [ "{\"@type\":\"Recipe\"}" ], "<body>Recipe</body>", {})
    end

    @recipe.reload
    assert_equal :failed, @recipe.import_status.to_sym
    assert_equal "Import from example.com failed.", @recipe.error_message
  end

  test "strips query string from source_url when logging failure" do
    secret_url = "https://example.com/recipe?auth=top-secret-token#part"
    result = RecipeImporter::Result.new(
      success?: false,
      recipe_attributes: {},
      cover_image_url: nil,
      error: "No recipe found",
      error_code: :no_recipe_found
    )
    job = RecipeContentImportJob.new

    logged = StringIO.new
    original_logger = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(logged)
    begin
      job.stub(:extract_from_content, result) do
        job.perform(@user.id, @recipe.id, secret_url, [], "", {})
      end
    ensure
      Rails.logger = original_logger
    end

    assert_not_includes logged.string, "top-secret-token"
    assert_includes logged.string, "https://example.com/recipe"
  end

  private

  def sample_png_bytes
    File.binread(Rails.root.join("test/fixtures/files/test_image.png"))
  end

  def success_result(cover_image_url:)
    RecipeImporter::Result.new(
      success?: true,
      recipe_attributes: { name: "Imported Recipe", ingredients: [ "1 cup flour" ], instructions: [ "Mix" ] },
      cover_image_url: cover_image_url,
      error: nil,
      error_code: nil
    )
  end
end
