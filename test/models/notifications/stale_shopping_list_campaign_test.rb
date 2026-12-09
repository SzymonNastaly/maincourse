require "test_helper"

class Notifications::StaleShoppingListCampaignTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
    @cookbook.shopping_list_items.delete_all
  end

  def stale_items(count: 3, age: 5.days)
    count.times.map do |i|
      item = @cookbook.shopping_list_items.create!(client_id: "stale-#{i}", name: "Item #{i}")
      item.update_columns(created_at: age.ago, updated_at: age.ago)
      item
    end
  end

  test "triggers at threshold and ignores checked or recently touched lists" do
    stale_items(count: 2)
    checked = @cookbook.shopping_list_items.create!(client_id: "done", name: "Done", checked_at: 4.days.ago)
    checked.update_columns(created_at: 5.days.ago, updated_at: 5.days.ago)
    assert_nil Notifications::StaleShoppingListCampaign.eligible_for(@user)

    third = @cookbook.shopping_list_items.create!(client_id: "stale-3", name: "Item 3")
    third.update_columns(created_at: 5.days.ago, updated_at: 5.days.ago)

    candidate = Notifications::StaleShoppingListCampaign.eligible_for(@user)
    assert_equal "stale_shopping_list", candidate.campaign
    assert_nil candidate.recipe
    assert_equal @cookbook, candidate.cookbook
    assert_includes candidate.body, "3 items"

    @cookbook.shopping_list_items.create!(client_id: "fresh", name: "Fresh item")
    assert_nil Notifications::StaleShoppingListCampaign.eligible_for(@user)
  end

  test "enforces a campaign-scoped cooldown" do
    stale_items

    NotificationDelivery.create!(
      user: @user, campaign: "resurface", cookbook: @cookbook, sent_at: 1.hour.ago
    )
    assert_not_nil Notifications::StaleShoppingListCampaign.eligible_for(@user)

    recent = NotificationDelivery.create!(
      user: @user, campaign: "stale_shopping_list", cookbook: @cookbook, sent_at: 5.days.ago
    )
    assert_nil Notifications::StaleShoppingListCampaign.eligible_for(@user)

    recent.update!(sent_at: 15.days.ago)
    assert_not_nil Notifications::StaleShoppingListCampaign.eligible_for(@user)
  end
end
