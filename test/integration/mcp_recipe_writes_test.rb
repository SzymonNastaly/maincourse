require "test_helper"

class McpRecipeWritesTest < ActionDispatch::IntegrationTest
  RISOTTO = {
    name: "Lemon risotto", ingredients: [ "200 g arborio rice", "1 lemon" ],
    instructions: [ "Toast the rice.", "Add stock slowly." ], servings: 2
  }.freeze

  setup do
    travel_to Time.zone.local(2026, 11, 20, 12)
    @user = User.create!(email_address: "cook@example.com", password: "password1234")
    @token = mcp_token_for(@user)
  end

  test "save_recipe saves the recipe and queues ingredient parsing" do
    result = nil
    assert_enqueued_with(job: ParseRecipeIngredientsJob) { result = call_tool(@token, "save_recipe", **RISOTTO) }

    recipe = @user.recipes.sole
    assert_equal false, result.fetch("isError")
    assert_equal "Saved \"Lemon risotto\" to My Recipes. View it or add your own photo: https://app.getmaincourse.com/recipes/#{recipe.id}",
      result.dig("content", 0, "text")
    assert_equal(
      { "recipe" => { "id" => recipe.id, "name" => "Lemon risotto", "cookbook" => "My Recipes",
                      "url" => "https://app.getmaincourse.com/recipes/#{recipe.id}" },
        "created" => true, "image" => nil, "imports_remaining" => 14 },
      result.fetch("structuredContent")
    )
    assert_equal [ "200 g arborio rice", "1 lemon" ], recipe.ingredients.map(&:raw)
    assert_equal [ "Toast the rice.", "Add stock slowly." ], recipe.instructions
    assert_equal [ @user.personal_cookbook, "completed", 2 ], [ recipe.cookbook, recipe.import_status, recipe.servings ]
  end

  test "the 16th save of the month on the free plan is refused" do
    15.times do |n|
      recipe = @user.personal_cookbook.recipes.create!(name: "Recipe #{n}", user: @user)
      @user.recipe_import_events.create!(recipe: recipe, source_type: "url")
    end

    result = call_tool(@token, "save_recipe", **RISOTTO)

    assert_equal true, result.fetch("isError")
    message = "The free plan's 15 recipes for this month are used up, so nothing was added. " \
      "More can be added from December 1, 2026, or with MainCourse Pro: https://app.getmaincourse.com/pro"
    assert_equal message, result.dig("content", 0, "text")
    assert_equal({ "code" => "import_limit_reached", "message" => message, "limit" => 15, "resets_on" => "2026-12-01" },
      result.dig("structuredContent", "error"))
    assert_equal 15, @user.recipes.count
  end

  test "a Pro user is not limited" do
    @user.update!(pro: true)
    15.times do |n|
      recipe = @user.personal_cookbook.recipes.create!(name: "Recipe #{n}", user: @user)
      @user.recipe_import_events.create!(recipe: recipe, source_type: "url")
    end

    result = call_tool(@token, "save_recipe", **RISOTTO)

    assert_equal [ true, nil ], result.fetch("structuredContent").values_at("created", "imports_remaining")
  end

  test "a retried save returns the first recipe and uses no slot, even at the limit" do
    14.times do |n|
      recipe = @user.personal_cookbook.recipes.create!(name: "Recipe #{n}", user: @user)
      @user.recipe_import_events.create!(recipe: recipe, source_type: "url")
    end
    first = call_tool(@token, "save_recipe", **RISOTTO).fetch("structuredContent")

    travel 9.minutes
    retried = call_tool(@token, "save_recipe", **RISOTTO)

    structured = retried.fetch("structuredContent")
    assert_equal false, retried.fetch("isError")
    assert_equal [ first.dig("recipe", "id"), false, 0 ],
      [ structured.dig("recipe", "id"), structured.fetch("created"), structured.fetch("imports_remaining") ]
    assert_equal "This recipe is already saved as \"Lemon risotto\" in My Recipes: https://app.getmaincourse.com/recipes/#{first.dig("recipe", "id")}",
      retried.dig("content", 0, "text")
    assert_equal 15, @user.recipes.count
  end

  test "the same recipe saved again after the retry window is a new recipe" do
    call_tool(@token, "save_recipe", **RISOTTO)
    travel 11.minutes

    assert_equal true, call_tool(@token, "save_recipe", **RISOTTO).dig("structuredContent", "created")
    assert_equal 2, @user.recipes.count
  end

  test "an image that cannot be used does not fail the save" do
    stub_request(:get, "https://example.com/risotto.jpg").to_return(status: 404)

    result = call_tool(@token, "save_recipe", **RISOTTO, image_url: "https://example.com/risotto.jpg")

    recipe = @user.recipes.sole
    assert_equal false, result.fetch("isError")
    assert_equal "Saved \"Lemon risotto\" to My Recipes. View it or add your own photo: https://app.getmaincourse.com/recipes/#{recipe.id}\n" \
      "The image was not used: it could not be downloaded.", result.dig("content", 0, "text")
    assert_equal({ "status" => "skipped", "reason" => "fetch_failed" }, result.dig("structuredContent", "image"))
    assert_not recipe.cover_image.attached?
  end

  test "an image is attached as the cover, and a retry does not download it again" do
    image = stub_request(:get, "https://example.com/risotto.png")
      .to_return(status: 200, body: file_fixture("test_image.png").binread, headers: { "Content-Type" => "image/png" })

    result = call_tool(@token, "save_recipe", **RISOTTO, image_url: "https://example.com/risotto.png")
    call_tool(@token, "save_recipe", **RISOTTO, image_url: "https://example.com/risotto.png")

    assert_equal({ "status" => "attached", "reason" => nil }, result.dig("structuredContent", "image"))
    assert @user.recipes.sole.cover_image.attached?
    assert_requested image, times: 1
  end

  test "saving into a cookbook the user does not have lists the cookbooks they have" do
    create_shared_cookbook_for(@user)

    result = call_tool(@token, "save_recipe", **RISOTTO, cookbook: "Famly")

    assert_equal "No cookbook named \"Famly\". Cookbooks: My Recipes, Our Kitchen.", result.dig("content", 0, "text")
    assert_equal "unknown_cookbook", result.dig("structuredContent", "error", "code")
    assert_equal 0, @user.recipes.count
  end

  test "an invalid recipe is answered with the validation errors" do
    result = call_tool(@token, "save_recipe", **RISOTTO, name: " ")

    assert_equal({ "code" => "validation_failed", "message" => "Name can't be blank.", "errors" => [ "Name can't be blank" ] },
      result.dig("structuredContent", "error"))
  end

  test "update_recipe replaces the ingredients and queues parsing" do
    recipe = @user.personal_cookbook.recipes.create!(name: "Soup", user: @user, servings: 2, ingredient_lines: [ "1 leek" ])

    result = nil
    assert_enqueued_with(job: ParseRecipeIngredientsJob, args: [ recipe.id ]) do
      result = call_tool(@token, "update_recipe", recipe_id: recipe.id, servings: 4, ingredients: [ "3 leeks", "500 g potatoes" ])
    end

    assert_equal "Updated \"Soup\": servings, ingredients. https://app.getmaincourse.com/recipes/#{recipe.id}",
      result.dig("content", 0, "text")
    assert_equal [ "servings", "ingredients" ], result.dig("structuredContent", "changed")
    assert_equal [ 4, [ "3 leeks", "500 g potatoes" ] ], [ recipe.reload.servings, recipe.ingredients.map(&:raw) ]
  end

  test "update_recipe moves a recipe to the shared cookbook" do
    kitchen = create_shared_cookbook_for(@user)
    recipe = @user.personal_cookbook.recipes.create!(name: "Soup", user: @user)

    result = call_tool(@token, "update_recipe", recipe_id: recipe.id, cookbook: "Our Kitchen")

    assert_equal "Our Kitchen", result.dig("structuredContent", "recipe", "cookbook")
    assert_equal kitchen, recipe.reload.cookbook
  end

  test "update_recipe refuses an empty change, a running import and another user's recipe" do
    recipe = @user.personal_cookbook.recipes.create!(name: "Soup", user: @user)
    pending = @user.personal_cookbook.recipes.create!(name: Recipe::IMPORT_PLACEHOLDER_NAME, user: @user, import_status: :pending)

    assert_equal [ "nothing_to_change", "Give at least one field to change." ],
      call_tool(@token, "update_recipe", recipe_id: recipe.id).dig("structuredContent", "error").values_at("code", "message")
    assert_equal [ "recipe_still_importing", "This recipe is still importing. Change it once the import has finished." ],
      call_tool(@token, "update_recipe", recipe_id: pending.id, name: "Mine").dig("structuredContent", "error").values_at("code", "message")
    assert_equal "recipe_not_found",
      call_tool(@token, "update_recipe", recipe_id: recipes(:one).id, name: "Mine").dig("structuredContent", "error", "code")
    assert_equal "Pasta Carbonara", recipes(:one).reload.name
  end

  test "update_recipe does not count toward the import allowance" do
    15.times { |n| @user.personal_cookbook.recipes.create!(name: "Recipe #{n}", user: @user) }

    result = call_tool(@token, "update_recipe", recipe_id: @user.recipes.first.id, name: "Renamed")

    assert_equal false, result.fetch("isError")
  end
end
