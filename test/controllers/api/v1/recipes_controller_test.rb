require "test_helper"

class Api::V1::RecipesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @other_user = users(:two)
    @cookbook = cookbooks(:one_personal)
    @other_cookbook = cookbooks(:two_personal)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  test "index returns user's recipes ordered by updated_at desc with expected fields" do
    get api_v1_recipes_url, headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_kind_of Array, json
    assert_equal 2, json.length

    recipe_names = json.map { |r| r["name"] }
    assert_includes recipe_names, "Pasta Carbonara"
    assert_includes recipe_names, "Caesar Salad"
    assert_not_includes recipe_names, "Chicken Curry"

    timestamps = json.map { |r| r["updated_at"] }
    assert_equal timestamps.sort.reverse, timestamps

    recipe = json.first
    %w[id name prep_time cook_time favorite cover_image_url cover_images starter_recipe_key updated_at].each do |field|
      assert recipe.key?(field), "Expected recipe JSON to include #{field}"
    end
  end

  test "index with favorites filter returns only favorites" do
    get api_v1_recipes_url, params: { favorites: "true" }, headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal 1, json.length
    assert_equal "Caesar Salad", json.first["name"]
    assert json.first["favorite"]
  end

  test "index rejects missing, expired, and revoked tokens" do
    get api_v1_recipes_url, as: :json
    assert_response :unauthorized

    get api_v1_recipes_url, headers: { "Authorization" => "Bearer test_token_expired" }, as: :json
    assert_response :unauthorized

    get api_v1_recipes_url, headers: { "Authorization" => "Bearer test_token_revoked" }, as: :json
    assert_response :unauthorized
  end

  test "batch returns recipe details with cursor paging" do
    recipe1 = recipes(:one)
    recipe2 = recipes(:three)

    recipe1.update!(updated_at: 2.days.ago)
    recipe2.update!(updated_at: 1.day.ago)

    get batch_api_v1_recipes_url, params: { limit: 1 }, headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal 1, json["recipes"].length
    assert json["next_cursor"].present?
    assert_equal recipe1.id, json["recipes"].first["id"]

    get batch_api_v1_recipes_url,
      params: { limit: 1, cursor: json["next_cursor"] },
      headers: @auth_headers,
      as: :json

    assert_response :success
    json2 = response.parsed_body
    assert_equal [ recipe2.id ], json2["recipes"].map { |r| r["id"] }
  end

  test "show returns recipe details" do
    recipe = recipes(:one)

    get api_v1_recipe_url(recipe), headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal recipe.id, json["id"]
    assert_equal recipe.name, json["name"]
    assert_equal recipe.prep_time, json["prep_time"]
    assert_equal recipe.cook_time, json["cook_time"]
    assert_equal recipe.servings, json["servings"]
    assert_equal recipe.ingredients.map(&:raw), json["ingredients"]
    assert_equal recipe.instructions, json["instructions"]
    assert json.key?("tags")
    assert json.key?("cover_images")
    assert json.key?("starter_recipe_key")
    assert json.key?("created_at")
    assert json.key?("updated_at")
  end

  test "show and batch expose ingredient enrichment, shopping defaults, and instruction timers" do
    recipe = recipes(:one)
    salt = recipe.ingredients.first
    salt.update!(
      canonical_name: "salt",
      canonical_unit: "teaspoon",
      category: "oils_spices_condiments",
      enrichment_version: Llm::IngredientInstructions::VERSION
    )
    quantityless = recipe.ingredients.second

    timer = { "text" => "10 minutes", "min_seconds" => 600, "max_seconds" => 600, "label" => "Boil", "per_side" => false }
    recipe.update_columns(
      instructions: [ "Boil for 10 minutes.", "Drain." ],
      instruction_timers: [ [ timer ], [] ],
      timers_version: Llm::TimerInstructions::VERSION
    )
    unparsed = recipes(:three)
    unparsed.update_columns(instruction_timers: [], timers_version: nil)

    get api_v1_recipe_url(recipe), headers: @auth_headers, as: :json
    assert_response :success
    show_ingredients = response.parsed_body["structured_ingredients"]
    salt_payload = show_ingredients.find { |entry| entry["id"] == salt.id }
    assert_equal "salt", salt_payload["canonical_name"]
    assert_equal "teaspoon", salt_payload["canonical_unit"]
    assert_equal "oils_spices_condiments", salt_payload["category"]
    assert_equal Llm::IngredientInstructions::VERSION, salt_payload["enrichment_version"]
    assert_equal false, salt_payload["shopping_default_included"]
    assert_equal true, show_ingredients.find { |entry| entry["id"] == quantityless.id }["shopping_default_included"]
    assert_equal [ [ timer ], [] ], response.parsed_body["instruction_timers"]

    get batch_api_v1_recipes_url, headers: @auth_headers, as: :json
    assert_response :success
    by_id = response.parsed_body["recipes"].index_by { |entry| entry["id"] }
    batch_ingredients = by_id[recipe.id]["structured_ingredients"]
    assert_equal false, batch_ingredients.find { |entry| entry["id"] == salt.id }["shopping_default_included"]
    assert_equal true, batch_ingredients.find { |entry| entry["id"] == quantityless.id }["shopping_default_included"]
    assert_equal [ [ timer ], [] ], by_id[recipe.id]["instruction_timers"]
    assert_equal Array.new(unparsed.instructions.size) { [] }, by_id[unparsed.id]["instruction_timers"]
  end

  test "show returns 404 for other user's recipe" do
    other_recipe = recipes(:two)

    get api_v1_recipe_url(other_recipe), headers: @auth_headers, as: :json

    assert_response :not_found
    assert_equal "Recipe not found", response.parsed_body["error"]
  end

  test "import creates recipe, records RecipeImportEvent, and enqueues job" do
    assert_enqueued_with(job: RecipeImportJob) do
      assert_difference "RecipeImportEvent.count", 1 do
        post import_api_v1_recipes_url,
          params: { url: "https://example.com/recipe" },
          headers: @auth_headers,
          as: :json
      end
    end

    assert_response :accepted
    json = response.parsed_body
    assert json["id"].present?
    assert_equal "pending", json["import_status"]

    recipe = Recipe.find(json["id"])
    assert_equal "Importing…", recipe.name
    assert_equal "https://example.com/recipe", recipe.source_url
    assert_equal @user.id, recipe.user_id

    event = @user.recipe_import_events.order(:id).last
    assert_equal recipe.id, event.recipe_id
    assert_equal "url", event.source_type
  end

  test "import returns error for localhost URL" do
    post import_api_v1_recipes_url,
      params: { url: "http://localhost/recipe" },
      headers: @auth_headers,
      as: :json

    assert_response :unprocessable_entity
  end

  test "import_with_content enqueues job with meta tags for cover fallback" do
    payload = {
      url: "https://example.com/recipe",
      json_ld: [ "{\"@type\":\"Recipe\"}" ],
      html: "<body><article>Recipe</article></body>",
      meta_tags: { "og:image" => "https://example.com/og-cover.jpg", "og:title" => "Example Recipe" },
      cover_image_candidates: [ "https://example.com/dom-cover.jpg", "https://example.com/dom-cover-2.jpg" ]
    }

    assert_enqueued_jobs 1, only: RecipeContentImportJob do
      post import_with_content_api_v1_recipes_url,
        params: payload,
        headers: @auth_headers,
        as: :json
    end

    assert_response :accepted

    job = enqueued_jobs.find { |entry| entry[:job] == RecipeContentImportJob }
    assert_not_nil job

    args = job[:args]
    assert_equal @user.id, args[0]
    assert_equal "https://example.com/recipe", args[2]
    assert_equal [ "{\"@type\":\"Recipe\"}" ], args[3]
    assert_equal "<body><article>Recipe</article></body>", args[4]
    assert_equal "https://example.com/og-cover.jpg", args[5]["og:image"]
    assert_equal "Example Recipe", args[5]["og:title"]
    assert_equal [ "https://example.com/dom-cover.jpg", "https://example.com/dom-cover-2.jpg" ], args[6]
  end

  test "import_with_content returns 413 when payload exceeds 2MB" do
    validation_result = Struct.new(:success?, :error).new(true, nil)
    validator = Struct.new(:result) do
      def validate
        result
      end
    end.new(validation_result)

    large_html = "a" * (2.megabytes + 1)

    RecipeImporters::UrlValidator.stub(:new, ->(*) { validator }) do
      assert_no_enqueued_jobs only: RecipeContentImportJob do
        post import_with_content_api_v1_recipes_url,
          params: { url: "https://example.com/recipe", json_ld: [], html: large_html },
          headers: @auth_headers,
          as: :json
      end
    end

    assert_response :payload_too_large
  end

  # extract_from_text tests

  test "extract_from_text creates recipe and enqueues job" do
    text = "Chocolate Cake\n\nIngredients:\n- 2 cups flour"

    assert_enqueued_with(job: RecipeTextExtractJob) do
      post extract_from_text_api_v1_recipes_url,
        params: { text: text },
        headers: @auth_headers,
        as: :json
    end

    assert_response :accepted
    json = response.parsed_body
    assert json["id"].present?
    assert_equal "pending", json["import_status"]

    recipe = Recipe.find(json["id"])
    assert_equal "Importing…", recipe.name
    assert_nil recipe.source_url
    assert_equal @user.id, recipe.user_id
  end

  # extract_from_image tests

  test "extract_from_image creates recipe and enqueues job" do
    image = fixture_file_upload("test/fixtures/files/test_image.png", "image/png")

    assert_enqueued_with(job: RecipeImageExtractJob) do
      post extract_from_image_api_v1_recipes_url,
        params: { image: image },
        headers: @auth_headers
    end

    assert_response :accepted
    json = response.parsed_body
    assert json["id"].present?
    assert_equal "pending", json["import_status"]

    recipe = Recipe.find(json["id"])
    assert_equal "Importing…", recipe.name
    assert_equal @user.id, recipe.user_id
    assert recipe.import_image.attached?
    assert_not recipe.cover_image.attached?
  end

  test "extract_from_image rejects signed blob ID string and SVG uploads" do
    other_recipe = recipes(:two)
    other_recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "other.png", content_type: "image/png"
    )

    post extract_from_image_api_v1_recipes_url,
      params: { image: other_recipe.cover_image.blob.signed_id },
      headers: @auth_headers,
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_image", response.parsed_body["error_code"]

    svg = Rack::Test::UploadedFile.new(
      StringIO.new("<svg xmlns='http://www.w3.org/2000/svg'/>"), "image/svg+xml", original_filename: "xss.svg"
    )
    post extract_from_image_api_v1_recipes_url,
      params: { image: svg },
      headers: @auth_headers
    assert_response :unprocessable_entity
    assert_equal "invalid_image", response.parsed_body["error_code"]
  end

  # Failed recipe handling tests

  test "index tracks first fetch of failed recipes" do
    recipe = @cookbook.recipes.create!(user: @user,
      name: "Failed Import",
      import_status: :failed,
      error_message: "Import from example.com failed."
    )
    assert_nil recipe.failed_recipe_fetched_at

    get api_v1_recipes_url, headers: @auth_headers, as: :json

    recipe.reload
    assert_not_nil recipe.failed_recipe_fetched_at
    assert_in_delta Time.current, recipe.failed_recipe_fetched_at, 2.seconds
  end

  test "index deletes failed recipes after 1 minute" do
    recipe = @cookbook.recipes.create!(user: @user,
      name: "Failed Import",
      import_status: :failed,
      error_message: "Import from example.com failed.",
      failed_recipe_fetched_at: 2.minutes.ago
    )

    assert_difference "@user.recipes.count", -1 do
      get api_v1_recipes_url, headers: @auth_headers, as: :json
    end

    assert_raises(ActiveRecord::RecordNotFound) { recipe.reload }
  end

  # MARK: - Destroy Tests

  test "destroy returns 204 on successful deletion" do
    recipe = @cookbook.recipes.create!(user: @user, name: "To Delete")

    delete api_v1_recipe_url(recipe), headers: @auth_headers, as: :json

    assert_response :no_content
    assert_nil Recipe.find_by(id: recipe.id)
  end

  test "destroy returns 422 when recipe is still planned" do
    recipe = recipes(:one)

    delete api_v1_recipe_url(recipe), headers: @auth_headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "Could not delete recipe", response.parsed_body["error"]
    assert Recipe.exists?(recipe.id)
  end

  test "destroy returns 404 when trying to delete another user's recipe" do
    other_recipe = @other_cookbook.recipes.create!(user: @other_user, name: "Other User's Recipe")

    delete api_v1_recipe_url(other_recipe), headers: @auth_headers, as: :json

    assert_response :not_found
    assert Recipe.exists?(other_recipe.id)
  end

  # MARK: - Update Tests

  test "update can change multiple fields at once and strips blank entries" do
    recipe = @cookbook.recipes.create!(user: @user, name: "Old", instructions: [ "b" ], notes: "old")
    recipe.update!(ingredient_lines: [ "a" ])

    assert_enqueued_jobs 1, only: ParseRecipeIngredientsJob do
      patch api_v1_recipe_url(recipe),
        params: { name: "New", ingredients: [ "x", "", "y" ], instructions: [ "z", "" ], notes: "new", prep_time: 10, cook_time: 20, servings: 4 },
        headers: @auth_headers,
        as: :json
    end

    assert_response :success
    json = response.parsed_body
    assert_equal "New", json["name"]
    assert_equal [ "x", "y" ], json["ingredients"]
    assert_equal [ "z" ], json["instructions"]
    assert_equal "new", json["notes"]
    assert_equal 10, json["prep_time"]
    assert_equal 20, json["cook_time"]
    assert_equal 4, json["servings"]
  end

  test "update with new instructions clears their timers and queues a parse" do
    recipe = @cookbook.recipes.create!(user: @user, name: "Test", instructions: [ "Boil 10 minutes." ])
    recipe.update_columns(
      instruction_timers: [ [ { "text" => "10 minutes", "min_seconds" => 600, "max_seconds" => 600, "label" => "Boil", "per_side" => false } ] ],
      timers_version: Llm::TimerInstructions::VERSION
    )

    assert_enqueued_with(job: ParseInstructionTimersJob, args: [ recipe.id ]) do
      patch api_v1_recipe_url(recipe), params: { instructions: [ "Boil 12 minutes.", "Drain." ] }, headers: @auth_headers, as: :json
    end

    assert_response :success
    assert_equal [ [], [] ], response.parsed_body["instruction_timers"]
  end

  test "update without instruction changes keeps timers and queues no parse" do
    timers = [ [ { "text" => "10 minutes", "min_seconds" => 600, "max_seconds" => 600, "label" => "Boil", "per_side" => false } ] ]
    recipe = @cookbook.recipes.create!(user: @user, name: "Test", instructions: [ "Boil 10 minutes." ])
    recipe.update_columns(instruction_timers: timers, timers_version: Llm::TimerInstructions::VERSION)

    assert_no_enqueued_jobs(only: ParseInstructionTimersJob) do
      patch api_v1_recipe_url(recipe), params: { name: "Renamed", instructions: [ "Boil 10 minutes." ] }, headers: @auth_headers, as: :json
    end

    assert_response :success
    assert_equal timers, response.parsed_body["instruction_timers"]
  end

  test "update attaches cover image" do
    recipe = @cookbook.recipes.create!(user: @user, name: "Test")
    image = fixture_file_upload("test/fixtures/files/test_image.png", "image/png")

    patch api_v1_recipe_url(recipe),
      params: { cover_image: image },
      headers: @auth_headers

    assert_response :success
    assert recipe.reload.cover_image.attached?
    json = response.parsed_body
    assert json["cover_image_url"].present?
    assert_equal %w[card hero thumb], json.fetch("cover_images").keys.sort
    assert json.dig("cover_images", "card").present?
    assert json.dig("cover_images", "hero").present?
    assert json.dig("cover_images", "thumb").present?
  end

  test "update rejects signed blob ID string and SVG cover_image uploads" do
    other_recipe = recipes(:two)
    other_recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "other.png", content_type: "image/png"
    )
    recipe = @cookbook.recipes.create!(user: @user, name: "Target")

    patch api_v1_recipe_url(recipe),
      params: { cover_image: other_recipe.cover_image.blob.signed_id },
      headers: @auth_headers,
      as: :json
    assert_response :unprocessable_entity
    assert_equal "invalid_image", response.parsed_body["error_code"]
    assert_not recipe.reload.cover_image.attached?

    svg = Rack::Test::UploadedFile.new(
      StringIO.new("<svg xmlns='http://www.w3.org/2000/svg'/>"), "image/svg+xml", original_filename: "xss.svg"
    )
    patch api_v1_recipe_url(recipe),
      params: { cover_image: svg },
      headers: @auth_headers
    assert_response :unprocessable_entity
    assert_equal "invalid_image", response.parsed_body["error_code"]
    assert_not recipe.reload.cover_image.attached?
  end

  test "update moving cookbook cleans up old cookbook meal plans and shopping items" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)
    recipe = recipes(:one)
    selected_plan = meal_plans(:selected_plan)
    shopping_item = @cookbook.shopping_list_items.create!(
      client_id: "api-move-1", name: "Eggs", source_recipe: recipe, user: @user
    )

    patch api_v1_recipe_url(recipe),
      params: { cookbook_id: shared.id },
      headers: @auth_headers,
      as: :json

    assert_response :success
    assert_equal shared.id, recipe.reload.cookbook_id
    assert_nil selected_plan.reload.selected_entry_id
    assert_equal 0, recipe.meal_plan_entries.count
    assert_nil shopping_item.reload.source_recipe_id
  end

  test "update returns 422 when moving to a cookbook the user does not belong to" do
    other_cookbook = Cookbook.create!(name: "Not Mine", personal: false)
    recipe = @cookbook.recipes.create!(user: @user, name: "Stuck")

    patch api_v1_recipe_url(recipe),
      params: { cookbook_id: other_cookbook.id },
      headers: @auth_headers,
      as: :json

    assert_response :unprocessable_entity
    assert_equal "Target cookbook not found or not accessible", response.parsed_body["error"]
    assert_equal @cookbook.id, recipe.reload.cookbook_id
  end

  test "update returns 404 for another user's recipe" do
    other_recipe = @other_cookbook.recipes.create!(user: @other_user, name: "Theirs")

    patch api_v1_recipe_url(other_recipe),
      params: { name: "Mine now" },
      headers: @auth_headers,
      as: :json

    assert_response :not_found
    assert_equal "Theirs", other_recipe.reload.name
  end

  test "update by collaborator in shared cookbook" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @other_user, role: :owner)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :collaborator)
    recipe = shared.recipes.create!(name: "Original", user: @other_user)

    patch api_v1_recipe_url(recipe),
      params: { name: "Edited by collaborator", ingredients: [ "new ingredient" ] },
      headers: @auth_headers.merge("X-Cookbook-Id" => shared.id.to_s),
      as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal "Edited by collaborator", json["name"]
    assert_equal [ "new ingredient" ], json["ingredients"]
  end

  test "cannot access shared cookbook recipe without X-Cookbook-Id header" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)
    recipe = shared.recipes.create!(name: "Shared Only", user: @user)

    delete api_v1_recipe_url(recipe), headers: @auth_headers, as: :json

    assert_response :not_found
  end
end
