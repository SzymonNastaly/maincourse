require "test_helper"

class Notifications::ImportFollowUpCampaignTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
    Recipe.where(cookbook: @cookbook).update_all(created_at: 1.year.ago)
  end

  def saved_recipe(created_at: 3.days.ago, name: "Ramen")
    recipe = @cookbook.recipes.create!(name: name, user: @user, import_status: :completed)
    recipe.update_column(:created_at, created_at)
    recipe
  end

  test "suggests the newest eligible recipe and ignores cookbooks the user left" do
    other = cookbooks(:two_personal).recipes.create!(name: "Left", user: @user, import_status: :completed)
    other.update_column(:created_at, 2.days.ago)
    assert_nil Notifications::ImportFollowUpCampaign.eligible_for(@user)

    saved_recipe(created_at: 6.days.ago, name: "Older")
    newer = saved_recipe(created_at: 2.days.ago, name: "Newer")

    candidate = Notifications::ImportFollowUpCampaign.eligible_for(@user)
    assert_equal newer, candidate.recipe
    assert_equal "import_follow_up", candidate.campaign
    assert_includes candidate.body, "Newer"
  end

  test "excludes recipes with post-import engagement while allowing import-time views" do
    recipe = saved_recipe
    RecipeEngagement.record_view!(user: @user, recipe: recipe, viewed_at: recipe.created_at + 1.minute)
    assert_equal recipe, Notifications::ImportFollowUpCampaign.eligible_for(@user)&.recipe

    RecipeEngagement.record_view!(user: @user, recipe: recipe, viewed_at: recipe.created_at + 2.days)
    assert_nil Notifications::ImportFollowUpCampaign.eligible_for(@user)

    [
      ->(r) { @cookbook.shopping_list_items.create!(client_id: "x1", name: "Noodles", source_recipe_id: r.id) },
      ->(r) { RecipeEngagement.mark_suggested!(user: @user, recipe: r) },
      ->(r) { RecipeEngagement.mark_cooked!(recipe: r) },
      ->(r) { RecipeEngagement.mark_added_to_list!(recipe: r) }
    ].each_with_index do |engage, i|
      r = saved_recipe(name: "Engaged #{i}")
      engage.call(r)
      assert_nil Notifications::ImportFollowUpCampaign.eligible_for(@user)
    end
  end
end
