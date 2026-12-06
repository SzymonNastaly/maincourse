require "test_helper"

class RecipeIngredientsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @recipe = recipes(:one)
  end

  test "ingredient lines replace the rows inside the save's transaction" do
    Recipe.transaction do
      @recipe.update!(ingredient_lines: [ " 200 g spaghetti ", "", "2 eggs" ])

      assert_equal [ [ 0, "200 g spaghetti" ], [ 1, "2 eggs" ] ], @recipe.ingredients.reload.pluck(:position, :raw)
      raise ActiveRecord::Rollback
    end

    assert_equal %w[spaghetti eggs parmesan pancetta], @recipe.ingredients.reload.map(&:raw)
    assert_no_enqueued_jobs only: ParseRecipeIngredientsJob
  end

  test "parsing is enqueued once after commit" do
    assert_enqueued_jobs 1, only: ParseRecipeIngredientsJob do
      @recipe.update!(ingredient_lines: [ "200 g spaghetti" ])
      @recipe.update!(name: "Carbonara")
    end

    assert_enqueued_with(job: ParseRecipeIngredientsJob, args: [ @recipe.id ])
    assert_equal [ "200 g spaghetti" ], @recipe.reload.ingredients.map(&:raw)
  end

  test "an invalid save changes nothing" do
    assert_not @recipe.update(name: "", ingredient_lines: [ "200 g spaghetti" ])

    assert_equal %w[spaghetti eggs parmesan pancetta], @recipe.ingredients.reload.map(&:raw)
    assert_no_enqueued_jobs only: ParseRecipeIngredientsJob
  end

  test "nil ingredient lines leave the rows alone" do
    @recipe.update!(name: "Carbonara", ingredient_lines: nil)

    assert_equal %w[spaghetti eggs parmesan pancetta], @recipe.ingredients.reload.map(&:raw)
    assert_no_enqueued_jobs only: ParseRecipeIngredientsJob
  end

  test "creating a recipe with lines writes its rows" do
    recipe = cookbooks(:one_personal).recipes.create!(name: "Toast", ingredient_lines: [ "bread", "butter" ])

    assert_equal %w[bread butter], recipe.reload.ingredients.map(&:raw)
    assert_enqueued_with(job: ParseRecipeIngredientsJob, args: [ recipe.id ])
  end

  test "persists enrichment returned by recipe extraction" do
    recipe = recipes(:one)

    recipe.replace_ingredients_from_hashes([ {
      raw: "2 EL Olivenöl",
      name: "Olivenöl",
      amount: 2,
      unit: "el",
      canonical_name: "olive oil",
      canonical_unit: "tablespoon",
      category: "oils_spices_condiments",
      enrichment_version: Llm::IngredientInstructions::VERSION
    } ])

    ingredient = recipe.ingredients.sole
    assert_equal "olive oil", ingredient.canonical_name
    assert_equal "tablespoon", ingredient.canonical_unit
    assert_equal "oils_spices_condiments", ingredient.category
    assert_equal Llm::IngredientInstructions::VERSION, ingredient.enrichment_version
  end
end
