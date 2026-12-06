require "test_helper"

class McpReadToolsTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @token = mcp_token_for(@user)
    @carbonara = recipes(:one)
  end

  test "search matches ingredient lines and leaves out other users' recipes" do
    result = call_tool(@token, "search_recipes", query: "pancetta")

    assert_equal false, result.fetch("isError")
    assert_equal "1 recipe matches \"pancetta\":\n1. Pasta Carbonara (My Recipes, 30 min, serves 4), id #{@carbonara.id}",
      result.dig("content", 0, "text")
    assert_equal(
      { "recipes" => [ { "id" => @carbonara.id, "name" => "Pasta Carbonara", "cookbook" => "My Recipes",
                         "url" => "https://app.getmaincourse.com/recipes/#{@carbonara.id}",
                         "total_time_minutes" => 30, "servings" => 4, "favorite" => false } ],
        "truncated" => false },
      result.fetch("structuredContent")
    )

    assert_equal "No recipes match \"chicken\".", call_tool(@token, "search_recipes", query: "chicken").dig("content", 0, "text")
  end

  test "search ignores case and accents" do
    brulee = @user.personal_cookbook.recipes.create!(name: "Crème Brûlée", user: @user)

    result = call_tool(@token, "search_recipes", query: "creme brulee")

    assert_equal [ brulee.id ], result.dig("structuredContent", "recipes").pluck("id")
  end

  test "search leaves out imports that have not finished and stops at the limit" do
    @user.personal_cookbook.recipes.create!(name: "Pasta pending", user: @user, import_status: :pending)
    @carbonara.update!(updated_at: 1.minute.from_now)

    result = call_tool(@token, "search_recipes", limit: 1)

    assert_equal "Most recently changed recipes:\n1. Pasta Carbonara (My Recipes, 30 min, serves 4), id #{@carbonara.id}\n" \
      "More recipes match; narrow the query.", result.dig("content", 0, "text")
    assert_equal true, result.dig("structuredContent", "truncated")
  end

  test "search in a named cookbook, and an unknown name lists the user's cookbooks" do
    kitchen = create_shared_cookbook_for(@user)
    tart = kitchen.recipes.create!(name: "Leek tart", user: @user, servings: 6, prep_time: 20, cook_time: 50)

    result = call_tool(@token, "search_recipes", cookbook: "our kitchen")
    assert_equal "Most recently changed recipes:\n1. Leek tart (Our Kitchen, 1 h 10 min, serves 6), id #{tart.id}",
      result.dig("content", 0, "text")

    result = call_tool(@token, "search_recipes", cookbook: "Famly")
    assert_equal true, result.fetch("isError")
    assert_equal "No cookbook named \"Famly\". Cookbooks: My Recipes, Our Kitchen.", result.dig("content", 0, "text")
    assert_equal({ "code" => "unknown_cookbook", "message" => "No cookbook named \"Famly\". Cookbooks: My Recipes, Our Kitchen.",
                   "cookbooks" => [ "My Recipes", "Our Kitchen" ] }, result.dig("structuredContent", "error"))
  end

  test "get_recipe returns the whole recipe" do
    @carbonara.update!(notes: "Use guanciale if you can.", source_url: "https://example.com/carbonara")

    result = call_tool(@token, "get_recipe", recipe_id: @carbonara.id)

    assert_equal <<~TEXT.chomp, result.dig("content", 0, "text")
      Pasta Carbonara (My Recipes), serves 4, prep 10 min, cook 20 min
      https://app.getmaincourse.com/recipes/#{@carbonara.id}

      Ingredients
      - spaghetti
      - eggs
      - parmesan
      - pancetta

      Steps
      1. Boil pasta
      2. Fry pancetta
      3. Mix eggs with cheese
      4. Combine all

      Notes
      Use guanciale if you can.

      Source: https://example.com/carbonara
    TEXT
    assert_equal(
      { "id" => @carbonara.id, "name" => "Pasta Carbonara", "cookbook" => "My Recipes",
        "url" => "https://app.getmaincourse.com/recipes/#{@carbonara.id}", "import_status" => "completed", "error_message" => nil,
        "servings" => 4, "prep_time_minutes" => 10, "cook_time_minutes" => 20,
        "ingredients" => %w[spaghetti eggs parmesan pancetta],
        "instructions" => [ "Boil pasta", "Fry pancetta", "Mix eggs with cheese", "Combine all" ],
        "notes" => "Use guanciale if you can.", "source_url" => "https://example.com/carbonara",
        "favorite" => false, "has_photo" => false },
      result.dig("structuredContent", "recipe")
    )
  end

  test "get_recipe leaves out a time of zero" do
    salad = recipes(:three)

    result = call_tool(@token, "get_recipe", recipe_id: salad.id)

    assert_equal "Caesar Salad (My Recipes), serves 2, prep 10 min", result.dig("content", 0, "text").lines.first.chomp
  end

  test "get_recipe reports an import that is still running" do
    pending = @user.personal_cookbook.recipes.create!(
      name: Recipe::IMPORT_PLACEHOLDER_NAME, user: @user, import_status: :pending, source_url: "https://example.com/soup"
    )

    result = call_tool(@token, "get_recipe", recipe_id: pending.id)

    assert_equal false, result.fetch("isError")
    assert_equal "Still importing from https://example.com/soup; check again shortly. https://app.getmaincourse.com/recipes/#{pending.id}",
      result.dig("content", 0, "text")
    assert_equal "pending", result.dig("structuredContent", "recipe", "import_status")
  end

  test "another user's recipe is not found" do
    other = recipes(:two)

    result = call_tool(@token, "get_recipe", recipe_id: other.id)

    assert_equal true, result.fetch("isError")
    assert_equal "No recipe with id #{other.id} in your cookbooks.", result.dig("content", 0, "text")
    assert_equal "recipe_not_found", result.dig("structuredContent", "error", "code")
  end

  test "a tool call counts as activity" do
    @user.update_column(:last_active_at, 2.days.ago)

    call_tool(@token, "search_recipes")

    assert_in_delta Time.current, @user.reload.last_active_at, 5.seconds
  end

  test "a schema violation is answered by the gem, before the tool runs" do
    result = call_tool(@token, "get_recipe", recipe_id: "abc")

    assert_equal true, result.fetch("isError")
    assert_match(/\AInvalid arguments: /, result.dig("content", 0, "text"))
  end
end
