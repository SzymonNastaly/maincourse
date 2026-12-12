require "test_helper"

class ShoppingList::RecipeItemsTest < ActiveSupport::TestCase
  setup do
    @recipe = recipes(:one)
    @recipe.update!(servings: 4, ingredient_lines: [ "400 g Spaghetti", "1 Prise Salz", "Basilikum" ])
    spaghetti, salt, basil = @recipe.ingredients.reload
    spaghetti.update!(name: "Spaghetti", amount: 400, unit: "g", canonical_name: "spaghetti")
    salt.update!(name: "Salz", amount: 1, unit: "Prise", canonical_name: "salt")
    basil.update!(note: "zum Garnieren")
  end

  test "describes each ingredient as a list item with staples marked" do
    entries = ShoppingList::RecipeItems.for(@recipe)

    assert_equal [
      [ "Spaghetti", "400 g", false ],
      [ "Salz", "1 Prise", true ],
      [ "Basilikum", "zum Garnieren", false ]
    ], entries.map { |entry| [ entry.name, entry.details, entry.staple ] }
  end

  test "keeps the original line when parsing would drop an informal quantity" do
    @recipe.ingredients.last.update!(raw: "A handful of basil", name: "basil", note: nil)
    assert_equal "A handful of basil", ShoppingList::RecipeItems.for(@recipe).last.name
  end

  test "scales amounts from the recipe's servings" do
    entries = ShoppingList::RecipeItems.for(@recipe, servings: 6)

    assert_equal [ "600 g", "1.5 Prise", "zum Garnieren" ], entries.map(&:details)
  end

  test "details keep a POSIX decimal point in any locale" do
    entries = I18n.with_locale(:de) { ShoppingList::RecipeItems.for(@recipe, servings: 6) }

    assert_equal "1.5 Prise", entries.second.details
  end
end
