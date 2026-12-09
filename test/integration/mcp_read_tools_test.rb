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
    assert_equal(
      { "recipes" => [ { "id" => @carbonara.id, "name" => "Pasta Carbonara", "cookbook" => "My Recipes",
                         "url" => "https://app.getmaincourse.com/recipes/#{@carbonara.id}",
                         "total_time_minutes" => 30, "servings" => 4, "favorite" => false } ],
        "truncated" => false },
      result.fetch("structuredContent")
    )

    assert_empty call_tool(@token, "search_recipes", query: "chicken").dig("structuredContent", "recipes")
  end

  test "search in a named cookbook, and an unknown name lists the user's cookbooks" do
    kitchen = create_shared_cookbook_for(@user)
    tart = kitchen.recipes.create!(name: "Leek tart", user: @user, servings: 6, prep_time: 20, cook_time: 50)

    result = call_tool(@token, "search_recipes", cookbook: "our kitchen")
    assert_equal [ tart.id ], result.dig("structuredContent", "recipes").pluck("id")

    result = call_tool(@token, "search_recipes", cookbook: "Famly")
    assert_equal true, result.fetch("isError")
    assert_equal "unknown_cookbook", result.dig("structuredContent", "error", "code")
    assert_equal [ "My Recipes", "Our Kitchen" ], result.dig("structuredContent", "error", "cookbooks")
  end

  test "get_recipe returns the whole recipe" do
    @carbonara.update!(notes: "Use guanciale if you can.", source_url: "https://example.com/carbonara")

    result = call_tool(@token, "get_recipe", recipe_id: @carbonara.id)

    assert_equal false, result.fetch("isError")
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

  test "another user's recipe is not found" do
    other = recipes(:two)

    result = call_tool(@token, "get_recipe", recipe_id: other.id)

    assert_equal true, result.fetch("isError")
    assert_equal "recipe_not_found", result.dig("structuredContent", "error", "code")
  end
end
