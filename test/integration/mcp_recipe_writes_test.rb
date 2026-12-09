require "test_helper"

class McpRecipeWritesTest < ActionDispatch::IntegrationTest
  RISOTTO = {
    name: "Lemon risotto", ingredients: [ "200 g arborio rice", "1 lemon" ],
    instructions: [ "Toast the rice.", "Add stock slowly." ], servings: 2
  }.freeze

  setup do
    travel_to Time.zone.local(2026, 11, 20, 12)
    @user = User.create!(email_address: "cook@example.com", password_digest: users(:one).password_digest)
    @token = mcp_token_for(@user)
  end

  test "save_recipe saves the recipe and queues ingredient parsing" do
    result = nil
    assert_enqueued_with(job: ParseRecipeIngredientsJob) { result = call_tool(@token, "save_recipe", **RISOTTO) }

    recipe = @user.recipes.sole
    assert_equal false, result.fetch("isError")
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

  test "the 16th save of the month on the free plan is refused, while Pro is unlimited" do
    15.times do |n|
      recipe = @user.personal_cookbook.recipes.create!(name: "Recipe #{n}", user: @user)
      @user.recipe_import_events.create!(recipe: recipe, source_type: "url")
    end

    result = call_tool(@token, "save_recipe", **RISOTTO)

    assert_equal true, result.fetch("isError")
    assert_equal [ "import_limit_reached", 15, "2026-12-01" ],
      result.dig("structuredContent", "error").values_at("code", "limit", "resets_on")
    assert_equal 15, @user.recipes.count

    @user.update!(pro: true)
    pro_result = call_tool(@token, "save_recipe", **RISOTTO)
    assert_equal false, pro_result.fetch("isError")
    assert_equal [ true, nil ], pro_result.fetch("structuredContent").values_at("created", "imports_remaining")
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
    assert_equal 15, @user.recipes.count
  end

  test "an image that cannot be used does not fail the save" do
    stub_request(:get, "https://example.com/risotto.jpg").to_return(status: 404)

    result = call_tool(@token, "save_recipe", **RISOTTO, image_url: "https://example.com/risotto.jpg")

    recipe = @user.recipes.sole
    assert_equal false, result.fetch("isError")
    assert_equal({ "status" => "skipped", "reason" => "fetch_failed" }, result.dig("structuredContent", "image"))
    assert_not recipe.cover_image.attached?
  end

  test "update_recipe replaces the ingredients and queues parsing" do
    recipe = @user.personal_cookbook.recipes.create!(name: "Soup", user: @user, servings: 2, ingredient_lines: [ "1 leek" ])

    result = nil
    assert_enqueued_with(job: ParseRecipeIngredientsJob, args: [ recipe.id ]) do
      result = call_tool(@token, "update_recipe", recipe_id: recipe.id, servings: 4, ingredients: [ "3 leeks", "500 g potatoes" ])
    end

    assert_equal false, result.fetch("isError")
    assert_equal [ "servings", "ingredients" ], result.dig("structuredContent", "changed")
    assert_equal [ 4, [ "3 leeks", "500 g potatoes" ] ], [ recipe.reload.servings, recipe.ingredients.map(&:raw) ]
  end

  test "update_recipe refuses an empty change, a running import and another user's recipe" do
    recipe = @user.personal_cookbook.recipes.create!(name: "Soup", user: @user)
    pending = @user.personal_cookbook.recipes.create!(name: Recipe::IMPORT_PLACEHOLDER_NAME, user: @user, import_status: :pending)

    assert_equal "nothing_to_change",
      call_tool(@token, "update_recipe", recipe_id: recipe.id).dig("structuredContent", "error", "code")
    assert_equal "recipe_still_importing",
      call_tool(@token, "update_recipe", recipe_id: pending.id, name: "Mine").dig("structuredContent", "error", "code")
    assert_equal "recipe_not_found",
      call_tool(@token, "update_recipe", recipe_id: recipes(:one).id, name: "Mine").dig("structuredContent", "error", "code")
    assert_equal "Pasta Carbonara", recipes(:one).reload.name
  end
end
