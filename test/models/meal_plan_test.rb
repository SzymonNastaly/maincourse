require "test_helper"

class MealPlanTest < ActiveSupport::TestCase
  test "selected entry must belong to self" do
    meal_plan = meal_plans(:today_plan)

    meal_plan.selected_entry = meal_plan_entries(:other_cookbook_entry)
    assert_not meal_plan.valid?
    assert_includes meal_plan.errors[:selected_entry], "must belong to this meal plan"

    meal_plan.selected_entry = meal_plan_entries(:today_entry_one)
    assert meal_plan.valid?
  end
end
