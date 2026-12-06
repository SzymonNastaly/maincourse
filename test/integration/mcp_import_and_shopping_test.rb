require "test_helper"

class McpImportAndShoppingTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(email_address: "cook@example.com", password: "password1234")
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
    assert_equal "Import started into My Recipes. It usually takes under a minute; recipe id #{recipe.id} will show the result: " \
      "https://app.getmaincourse.com/recipes/#{recipe.id}", results.first.dig("content", 0, "text")
    assert_equal "This link is already being imported into My Recipes. It usually takes under a minute; recipe id #{recipe.id} " \
      "will show the result: https://app.getmaincourse.com/recipes/#{recipe.id}", results.last.dig("content", 0, "text")
    assert_equal(
      { "recipe" => { "id" => recipe.id, "name" => "Importing…", "cookbook" => "My Recipes",
                      "url" => "https://app.getmaincourse.com/recipes/#{recipe.id}" },
        "import_status" => "pending", "imports_remaining" => 14 },
      results.last.fetch("structuredContent")
    )
  end

  test "a link to a private address is refused" do
    result = call_tool(@token, "import_recipe_from_url", url: "http://10.0.0.1/recipe")

    assert_equal true, result.fetch("isError")
    assert_equal [ "invalid_url", "That link cannot be imported: URLs pointing to private or internal addresses are not allowed." ],
      result.dig("structuredContent", "error").values_at("code", "message")
    assert_no_enqueued_jobs only: RecipeImportJob
  end

  test "a recipe's ingredients go on its cookbook's list without staples" do
    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id)

    assert_equal false, result.fetch("isError")
    assert_equal "Added 2 items to the My Recipes shopping list: leeks (3), potatoes (500 g). Left out staples: salt, water. " \
      "https://app.getmaincourse.com/shopping_list", result.dig("content", 0, "text")
    assert_equal(
      { "cookbook" => "My Recipes", "url" => "https://app.getmaincourse.com/shopping_list",
        "added" => [ { "name" => "leeks", "details" => "3" }, { "name" => "potatoes", "details" => "500 g" } ],
        "skipped_staples" => [ "salt", "water" ], "not_found" => [], "not_scaled" => [] },
      result.fetch("structuredContent")
    )
    assert_equal [ [ "leeks", "3", @soup.id ], [ "potatoes", "500 g", @soup.id ] ],
      @user.personal_cookbook.shopping_list_items.order(:name).pluck(:name, :details, :source_recipe_id)
  end

  test "quantities scale to the servings asked for" do
    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, servings: 6)

    assert_equal [ { "name" => "leeks", "details" => "4.5" }, { "name" => "potatoes", "details" => "750 g" } ],
      result.dig("structuredContent", "added")
  end

  test "lines not read yet are matched by word and reported as not scaled" do
    tart = @user.personal_cookbook.recipes.create!(name: "Tart", user: @user, servings: 4,
      ingredient_lines: [ "1 lemon", "200 g flour", "lemon zest" ])

    result = call_tool(@token, "add_to_shopping_list", recipe_id: tart.id, servings: 8, exclude: [ "Lemon" ])

    assert_equal "Added 1 item to the My Recipes shopping list: 200 g flour. Not scaled to 8 servings, because MainCourse " \
      "has not read their quantities yet: 200 g flour. https://app.getmaincourse.com/shopping_list", result.dig("content", 0, "text")
    assert_equal [ [ "200 g flour" ], [] ], result.fetch("structuredContent").values_at("not_scaled", "not_found")
  end

  test "staples are added when asked for, and excluded names are left off" do
    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, include_staples: true, exclude: [ "Potatoes", "parsley" ])

    assert_equal [ "leeks", "salt", "water" ], result.dig("structuredContent", "added").pluck("name")
    assert_equal [ [], [ "parsley" ] ], result.fetch("structuredContent").values_at("skipped_staples", "not_found")
  end

  test "the same call twice leaves one row per item" do
    arguments = { recipe_id: @soup.id, items: [ { name: "Oat milk", details: "2 l" } ] }
    call_tool(@token, "add_to_shopping_list", **arguments)
    @user.personal_cookbook.shopping_list_items.update_all(checked_at: Time.current)

    call_tool(@token, "add_to_shopping_list", **arguments, items: [ { name: "oat milk ", details: "1 l" } ])

    assert_equal [ [ "leeks", nil ], [ "oat milk", nil ], [ "potatoes", nil ] ],
      @user.personal_cookbook.shopping_list_items.order(:name).pluck(:name, :checked_at)
  end

  test "free-form items go to the named cookbook's list, or to the recipe's list" do
    kitchen = create_shared_cookbook_for(@user)

    call_tool(@token, "add_to_shopping_list", cookbook: "Our Kitchen", items: [ { name: "Coffee" } ])
    assert_equal [ "Coffee" ], kitchen.shopping_list_items.pluck(:name)

    @soup.update!(cookbook: kitchen)
    call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, items: [ { name: "Bread" } ])
    assert_equal %w[Bread Coffee leeks potatoes], kitchen.shopping_list_items.order(:name).pluck(:name)
    assert_empty @user.personal_cookbook.shopping_list_items
  end

  test "a cookbook that is not the recipe's is refused" do
    kitchen = create_shared_cookbook_for(@user)
    @soup.update!(cookbook: kitchen)

    result = call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, cookbook: "My Recipes")

    assert_equal [ "unknown_cookbook", "\"Leek soup\" is in Our Kitchen, so its ingredients go to the Our Kitchen shopping list. " \
      "Leave out the cookbook to add them there." ], result.dig("structuredContent", "error").values_at("code", "message")
    assert_empty ShoppingListItem.where(cookbook: [ kitchen, @user.personal_cookbook ])
  end

  test "a call with nothing to add is refused" do
    assert_equal "Give a recipe_id, items, or both.",
      call_tool(@token, "add_to_shopping_list").dig("structuredContent", "error", "message")
    assert_equal "Nothing was added: every ingredient of \"Leek soup\" was left out or is a staple. " \
      "Ingredients: leeks, potatoes, salt, water.",
      call_tool(@token, "add_to_shopping_list", recipe_id: @soup.id, exclude: %w[leeks potatoes]).dig("content", 0, "text")
  end
end
