require "test_helper"

class Api::V1::RecipesControllerImportLimitTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  test "import endpoints return 403 when limit reached" do
    fill_import_limit(@user)

    post import_api_v1_recipes_url,
      params: { url: "https://example.com/recipe" },
      headers: @auth_headers,
      as: :json
    assert_response :forbidden
    json = response.parsed_body
    assert_equal "import_limit_reached", json["error_code"]
    assert_equal "Monthly import limit reached", json["error"]
    assert_equal User::FREE_MONTHLY_IMPORT_LIMIT, json["limit"]

    post import_with_content_api_v1_recipes_url,
      params: { url: "https://example.com/recipe", html: "<html></html>" },
      headers: @auth_headers,
      as: :json
    assert_response :forbidden
    assert_equal "import_limit_reached", response.parsed_body["error_code"]

    post extract_from_text_api_v1_recipes_url,
      params: { text: "Some recipe" },
      headers: @auth_headers,
      as: :json
    assert_response :forbidden
    assert_equal "import_limit_reached", response.parsed_body["error_code"]

    image = fixture_file_upload("test/fixtures/files/test_image.png", "image/png")
    post extract_from_image_api_v1_recipes_url,
      params: { image: image },
      headers: @auth_headers
    assert_response :forbidden
    assert_equal "import_limit_reached", response.parsed_body["error_code"]
  end

  test "pro users bypass import limit" do
    @user.update!(pro: true)
    fill_import_limit(@user)

    assert_enqueued_with(job: RecipeImportJob) do
      post import_api_v1_recipes_url,
        params: { url: "https://example.com/recipe" },
        headers: @auth_headers,
        as: :json
    end

    assert_response :accepted
  end

  test "deleting an imported recipe does not restore monthly import quota" do
    (User::FREE_MONTHLY_IMPORT_LIMIT - 1).times do
      @user.recipe_import_events.create!(source_type: "url")
    end

    post import_api_v1_recipes_url,
      params: { url: "https://example.com/recipe" },
      headers: @auth_headers,
      as: :json
    assert_response :accepted

    imported_recipe_id = response.parsed_body["id"]
    delete api_v1_recipe_url(imported_recipe_id), headers: @auth_headers, as: :json
    assert_response :no_content

    assert_equal User::FREE_MONTHLY_IMPORT_LIMIT, @user.monthly_import_count

    post import_api_v1_recipes_url,
      params: { url: "https://example.com/another-recipe" },
      headers: @auth_headers,
      as: :json
    assert_response :forbidden
    assert_equal "import_limit_reached", response.parsed_body["error_code"]
  end

  private

  def fill_import_limit(user)
    needed = User::FREE_MONTHLY_IMPORT_LIMIT - user.monthly_import_count
    needed.times { user.recipe_import_events.create!(source_type: "url") }
  end
end
