require "test_helper"

class Recipes::MoveTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @source = cookbooks(:one_personal)
    @destination = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: @destination, user: @user, role: :owner)
  end

  test "cleans up old cookbook meal plan selections, entries, and shopping list references" do
    recipe = recipes(:one)
    selected_plan = meal_plans(:selected_plan)
    selected_entry = meal_plan_entries(:selected_entry)
    assert_equal recipe.id, selected_entry.recipe_id
    assert_equal selected_entry.id, selected_plan.selected_entry_id

    today_entry = meal_plan_entries(:today_entry_one)
    assert_equal recipe.id, today_entry.recipe_id

    shopping_item = @source.shopping_list_items.create!(
      client_id: "move-cleanup-1",
      name: "Pancetta",
      source_recipe: recipe,
      user: @user
    )

    Recipes::Move.call(recipe: recipe, destination_cookbook: @destination)

    assert_equal @destination.id, recipe.reload.cookbook_id
    assert_nil selected_plan.reload.selected_entry_id
    assert_nil selected_plan.selected_by_user_id
    assert_nil selected_plan.selected_at
    assert_not MealPlanEntry.exists?(selected_entry.id)
    assert_not MealPlanEntry.exists?(today_entry.id)
    assert_nil shopping_item.reload.source_recipe_id
  end

  test "is a no-op when destination equals current cookbook" do
    recipe = recipes(:one)
    selected_plan = meal_plans(:selected_plan)
    selected_entry_id = selected_plan.selected_entry_id

    Recipes::Move.call(recipe: recipe, destination_cookbook: @source)

    assert_equal @source.id, recipe.reload.cookbook_id
    assert_equal selected_entry_id, selected_plan.reload.selected_entry_id
    assert MealPlanEntry.exists?(selected_entry_id)
  end

  test "rejects move when recipe moved concurrently away from expected cookbook" do
    recipe = recipes(:one)
    other_cookbook = cookbooks(:two_personal)
    recipe.update_column(:cookbook_id, other_cookbook.id)

    assert_raises(Recipes::Move::Unauthorized) do
      Recipes::Move.call(
        recipe: recipe,
        destination_cookbook: @destination,
        expected_cookbook: @source,
        user: @user
      )
    end

    assert_equal other_cookbook.id, recipe.reload.cookbook_id
  end
end
