require "test_helper"

class CookbookTest < ActiveSupport::TestCase
  test "default-named cookbook displays in the current language while stored names are never translated" do
    personal = cookbooks(:one_personal)

    assert_equal "My Recipes", personal.display_name
    assert_equal "Meine Rezepte", I18n.with_locale(:de) { personal.display_name }
    assert_equal "Moje przepisy", I18n.with_locale(:pl) { personal.display_name }

    shared = Cookbook.new(name: "My Recipes", personal: false)
    assert_equal "My Recipes", I18n.with_locale(:de) { shared.display_name }
  end

  test "renaming a default-named cookbook keeps the new name in every language" do
    cookbook = cookbooks(:one_personal)
    cookbook.update!(name: "Szymon's kitchen")

    assert_not cookbook.default_name?
    assert_equal "Szymon's kitchen", I18n.with_locale(:de) { cookbook.display_name }
  end

  test "destroying cookbook with planned recipes succeeds" do
    cookbook = cookbooks(:one_personal)
    recipe = cookbook.recipes.first
    meal_plan = cookbook.meal_plans.create!(date: 1.year.from_now.to_date)
    meal_plan.entries.create!(recipe: recipe, proposed_by_user: users(:one))

    assert_nothing_raised do
      cookbook.destroy!
    end

    assert_not MealPlan.exists?(meal_plan.id)
    assert_not MealPlanEntry.exists?(meal_plan_id: meal_plan.id)
    assert_not Recipe.exists?(recipe.id)
  end

  test "destroying cookbook with notification deliveries nullifies the delivery's cookbook_id" do
    cookbook = cookbooks(:one_personal)
    delivery = NotificationDelivery.create!(
      user: users(:one), campaign: "resurface", cookbook: cookbook, sent_at: 1.hour.ago
    )

    cookbook.destroy!

    assert_nil Cookbook.find_by(id: cookbook.id)
    assert_equal delivery.id, NotificationDelivery.find(delivery.id).id
    assert_nil NotificationDelivery.find(delivery.id).cookbook_id
  end
end
