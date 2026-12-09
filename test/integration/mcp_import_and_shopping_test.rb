require "test_helper"

class McpImportAndShoppingTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email_address: "cook@example.com", password_digest: users(:one).password_digest)
    @token = mcp_token_for(@user)
    @soup = @user.personal_cookbook.recipes.create!(name: "Leek soup", user: @user, servings: 4)
    [
      { raw: "3 leeks", name: "leeks", amount: 3, canonical_name: "leek" },
      { raw: "500 g potatoes", name: "potatoes", amount: 500, unit: "g", canonical_name: "potato" },
      { raw: "salt", name: "salt", canonical_name: "salt" },
      { raw: "1 l water", name: "water", amount: 1, unit: "l", canonical_name: "water" }
    ].each_with_index do |attributes, position|
      @soup.ingredients.create!(position:, enrichment_version: Llm::IngredientInstructions::VERSION, **attributes)
    end
  end

  test "an import starts once, however often the call is retried" do
    results = []
    assert_enqueued_jobs 1, only: RecipeImportJob do
      2.times { results << call_tool(@token, "import_recipe_from_url", url: "https://example.com/soup") }
    end

    recipe = @user.recipes.pending.sole
    expected = {
      "recipe" => { "id" => recipe.id, "name" => "Importing…", "cookbook" => "My Recipes",
                    "url" => "https://app.getmaincourse.com/recipes/#{recipe.id}" },
      "import_status" => "pending", "imports_remaining" => 14
    }
    assert_equal false, results.first.fetch("isError")
    assert_equal false, results.last.fetch("isError")
    assert_equal expected, results.first.fetch("structuredContent")
    assert_equal expected, results.last.fetch("structuredContent")
  end

  test "a link to a private address is refused" do
    result = call_tool(@token, "import_recipe_from_url", url: "http://10.0.0.1/recipe")

    assert_equal true, result.fetch("isError")
    assert_equal "invalid_url", result.dig("structuredContent", "error", "code")
    assert_no_enqueued_jobs only: RecipeImportJob
  end

  test "a recipe's ingredients go on its cookbook's list without staples" do
    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id)

    assert_equal false, result.fetch("isError")
    assert_equal(
      { "cookbook" => "My Recipes", "url" => "https://app.getmaincourse.com/shopping_list",
        "added" => [ { "name" => "leeks", "details" => "3" }, { "name" => "potatoes", "details" => "500 g" } ],
        "skipped_staples" => [ "salt", "water" ], "not_found" => [], "not_scaled" => [] },
      result.fetch("structuredContent")
    )
    assert_equal [ [ "leeks", "3", @soup.id ], [ "potatoes", "500 g", @soup.id ] ],
      @user.personal_cookbook.shopping_list_items.order(:name).pluck(:name, :details, :source_recipe_id)
  end

  test "the same call twice leaves one row per item" do
    arguments = { recipe_id: @soup.id, items: [ { name: "Oat milk", details: "2 l" } ] }
    call_tool(@token, "add_to_shopping_list", **arguments)
    @user.personal_cookbook.shopping_list_items.update_all(checked_at: Time.current)

    call_tool(@token, "add_to_shopping_list", **arguments, items: [ { name: "oat milk ", details: "1 l" } ])

    assert_equal [ [ "leeks", nil ], [ "oat milk", nil ], [ "potatoes", nil ] ],
      @user.personal_cookbook.shopping_list_items.order(:name).pluck(:name, :checked_at)
  end

  test "a cookbook that is not the recipe's is refused" do
    kitchen = create_shared_cookbook_for(@user)
    @soup.update!(cookbook: kitchen)

    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, cookbook: "My Recipes")

    assert_equal true, result.fetch("isError")
    assert_equal "unknown_cookbook", result.dig("structuredContent", "error", "code")
    assert_empty ShoppingListItem.where(cookbook: [ kitchen, @user.personal_cookbook ])
  end
end
