require "test_helper"

class RecipeSearchTest < ActiveSupport::TestCase
  setup do
    @cookbook = cookbooks(:one_personal)
  end

  test "ignores case and accents in names, steps and ingredient lines" do
    recipe = @cookbook.recipes.create!(name: "Łosoś w Śmietanie", instructions: [ "Den Weißkohl hobeln." ], user: users(:one))
    recipe.ingredients.create!(raw: "2 Äpfel", position: 0)

    [ "losos", "ŚMIETANIE", "apfel", "weisskohl" ].each do |query|
      assert_equal [ recipe ], @cookbook.recipes.search(query).to_a, "expected #{query.inspect} to match"
    end
  end

  test "matches an ingredient line only within the current scope" do
    assert_equal [ recipes(:one) ], Recipe.search("pancetta").order(:id).to_a
    assert_equal [], Recipe.where(cookbook: cookbooks(:two_personal)).search("pancetta").to_a
  end

  test "a blank query leaves the scope unchanged" do
    expected = [ recipes(:one), recipes(:three) ].sort_by(&:id)

    assert_equal expected, @cookbook.recipes.search("  ").order(:id).to_a
    assert_equal expected, @cookbook.recipes.search(nil).order(:id).to_a
  end
end
