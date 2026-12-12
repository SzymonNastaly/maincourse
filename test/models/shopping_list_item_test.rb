require "test_helper"

class ShoppingListItemTest < ActiveSupport::TestCase
  test "cleanup_stale_checked_for destroys stale checked items only in the target cookbook" do
    cookbook = cookbooks(:one_personal)
    stale = shopping_list_items(:stale_checked_butter)
    recent = shopping_list_items(:checked_eggs)
    other_item = shopping_list_items(:other_user_item)

    ShoppingListItem.cleanup_stale_checked_for(cookbook)

    assert_raises(ActiveRecord::RecordNotFound) { stale.reload }
    assert_nothing_raised { recent.reload }
    assert_nothing_raised { other_item.reload }
  end
end
