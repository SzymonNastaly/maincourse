require "test_helper"

module Recipes
  class ShoppingListItemsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @recipe = recipes(:one)
      @list = @recipe.cookbook.shopping_list_items
      sign_in_as @user
    end

    test "adds only selected ingredients, scaled including notes, and keeps a late addition" do
      pasta = ingredients(:one_spaghetti)
      pasta.update!(amount: 100, unit: "g", note: "dry")
      bread = shopping_list_items(:unchecked_bread)
      bread.update!(created_at: 4.days.ago)
      get recipe_path(@recipe)
      assert_select "#add-to-list", /Bread/
      assert_select "input[name='remove_client_ids[]'][value=?]", bread.client_id
      assert_select "input[name='remove_client_ids[]'][value=?]", "client-eggs", count: 0

      @list.create!(client_id: "late", name: "Coffee")
      post recipe_shopping_list_items_path(@recipe), params: {
        ingredient_ids: [ pasta.id, ingredients(:one_pancetta).id ], servings: 6,
        remove_client_ids: [ bread.client_id ]
      }
      assert_redirected_to shopping_list_items_path
      assert_equal %w[Coffee Milk pancetta spaghetti], @list.unchecked.pluck(:name).sort
      assert_equal "150 g, dry", @list.find_by!(name: "spaghetti").details
      assert_nil @list.find_by!(name: "pancetta").details
      assert_not_nil @recipe.recipe_engagements.find_by!(user: @user).added_to_list_at
    end

    test "only outstanding items determine when a review is due" do
      @list.checked.update_all(created_at: 4.days.ago)
      added_at = 35.hours.ago.change(usec: 0)
      @list.unchecked.update_all(created_at: added_at)
      get recipe_path(@recipe)
      review_at = css_select("#add-to-list").first["data-list-review-due-value"]
      assert_equal added_at + 36.hours, Time.iso8601(review_at)
      assert_select "input[name='remove_client_ids[]']", count: 2
    end

    test "an empty or stale selection never removes groceries" do
      before = @list.ids.sort
      [ [], [ ingredients(:one_eggs).id, ingredients(:two_chicken).id ] ].each do |selection|
        post recipe_shopping_list_items_path(@recipe), params: {
          ingredient_ids: selection, remove_client_ids: [ "client-bread" ]
        }
        assert_redirected_to @recipe
        assert_equal before, @list.reload.ids.sort
      end
    end

    test "cannot add from another user's recipe" do
      assert_no_difference "ShoppingListItem.count" do
        post recipe_shopping_list_items_path(recipes(:two)), params: { ingredient_ids: [ ingredients(:two_chicken).id ] }
      end

      assert_redirected_to recipes_path
    end
  end
end
