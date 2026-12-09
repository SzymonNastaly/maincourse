require "test_helper"

class MealPlanEntryTest < ActiveSupport::TestCase
  test "recipe must belong to same cookbook as meal plan" do
    entry = MealPlanEntry.new(
      meal_plan: meal_plans(:today_plan),
      recipe: recipes(:two),
      proposed_by_user: users(:one)
    )

    assert_not entry.valid?
    assert_includes entry.errors[:recipe], "must belong to the same cookbook as the meal plan"
  end

  test "recipe deletion is blocked while meal plan entries exist" do
    recipe = recipes(:one)
    entry_ids = recipe.meal_plan_entries.pluck(:id)
    assert entry_ids.any?

    assert_no_difference "MealPlanEntry.count" do
      assert_not recipe.destroy
    end

    assert_match(/dependent/i, recipe.errors[:base].join(" "))
    assert_equal entry_ids.sort, MealPlanEntry.where(id: entry_ids).pluck(:id).sort
  end
end
