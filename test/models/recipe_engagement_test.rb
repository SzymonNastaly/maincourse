require "test_helper"

class RecipeEngagementTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @recipe = recipes(:one)
  end

  test "record_view! creates, increments, and keeps the latest view timestamp" do
    later = Time.current
    earlier = later - 1.day

    first = RecipeEngagement.record_view!(user: @user, recipe: @recipe, viewed_at: later)
    assert_equal 1, first.view_count

    second = RecipeEngagement.record_view!(user: @user, recipe: @recipe, viewed_at: earlier)
    assert_equal 2, second.view_count
    assert_in_delta later.to_i, second.last_viewed_at.to_i, 1
  end

  test "credits cookbook members with first added_to_list timestamp and latest cooked timestamp" do
    cookbook = Cookbook.create!(name: "Shared", personal: false)
    cookbook.cookbook_memberships.create!(user: @user, role: :owner)
    cookbook.cookbook_memberships.create!(user: users(:two), role: :collaborator)
    recipe = cookbook.recipes.create!(name: "Stew", user: @user)

    first_added = 3.days.ago
    RecipeEngagement.mark_added_to_list!(recipe: recipe, at: first_added)
    RecipeEngagement.mark_added_to_list!(recipe: recipe, at: Time.current)

    RecipeEngagement.mark_cooked!(recipe: recipe, at: 5.days.ago)
    latest_cooked = Time.current
    RecipeEngagement.mark_cooked!(recipe: recipe, at: latest_cooked)

    engagements = RecipeEngagement.where(recipe_id: recipe.id)
    assert_equal 2, engagements.count
    engagements.each do |engagement|
      assert_in_delta first_added.to_i, engagement.added_to_list_at.to_i, 1
      assert_in_delta latest_cooked.to_i, engagement.cooked_at.to_i, 1
    end
  end
end
