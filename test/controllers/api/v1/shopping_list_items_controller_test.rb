require "test_helper"

class Api::V1::ShoppingListItemsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @other_user = users(:two)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  # ===================
  # INDEX
  # ===================

  test "index returns user's shopping list items ordered with expected fields" do
    get api_v1_shopping_list_items_url, headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_kind_of Array, json

    names = json.map { |i| i["name"] }
    assert_includes names, "Milk"
    assert_includes names, "Bread"
    assert_not_includes names, "Rice"

    client_ids = json.map { |i| i["client_id"] }
    assert_not_includes client_ids, shopping_list_items(:other_user_item).client_id

    first_checked_index = json.index { |i| i["checked_at"].present? }
    if first_checked_index
      unchecked_after = json[first_checked_index..].any? { |i| i["checked_at"].nil? }
      assert_not unchecked_after, "Unchecked items should appear before checked items"
    end

    item = json.first
    %w[id client_id name details checked_at source_recipe_id created_at updated_at category canonical_name].each do |field|
      assert item.key?(field), "Expected shopping list item JSON to include #{field}"
    end
    assert_equal true, item["category_pending"]
  end

  test "index cleans up stale checked items" do
    stale = shopping_list_items(:stale_checked_butter)

    get api_v1_shopping_list_items_url, headers: @auth_headers, as: :json

    assert_response :success
    assert_raises(ActiveRecord::RecordNotFound) { stale.reload }
    ids = response.parsed_body.map { |i| i["id"] }
    assert_not_includes ids, stale.id
  end

  # ===================
  # CREATE
  # ===================

  test "create with bulk items persists details, source_recipe_id, and category hints" do
    recipe = recipes(:one)

    post api_v1_shopping_list_items_url,
      params: { items: [
        { client_id: "bulk-1", name: "Tomato", details: "200g, halved", source_recipe_id: recipe.id },
        { client_id: "bulk-2", name: "Hafermilch", category: "beverages", canonical_name: "oat milk" }
      ] },
      headers: @auth_headers,
      as: :json

    assert_response :created
    json = response.parsed_body
    assert_equal 2, json.size

    tomato = json.find { |i| i["client_id"] == "bulk-1" }
    assert_equal "Tomato", tomato["name"]
    assert_equal "200g, halved", tomato["details"]
    assert_equal recipe.id, tomato["source_recipe_id"]

    milk = json.find { |i| i["client_id"] == "bulk-2" }
    assert_equal "beverages", milk["category"]
    assert_equal "oat milk", milk["canonical_name"]
    assert_equal true, milk["category_pending"]
  end

  test "create rolls back all items when any item is invalid" do
    assert_no_difference "ShoppingListItem.count" do
      post api_v1_shopping_list_items_url,
        params: { items: [
          { client_id: "rollback-1", name: "Flour" },
          { client_id: "", name: "" }
        ] },
        headers: @auth_headers,
        as: :json
    end

    assert_response :unprocessable_entity
  end

  test "review removes only selected outstanding items and returns the resulting list, even on replay" do
    list = cookbooks(:one_personal).shopping_list_items
    removed = 5.times.map { |i| list.create!(name: "Leftover #{i}", client_id: "old-#{i}").client_id }
    list.create!(name: "Coffee", client_id: "late")
    params = {
      remove_client_ids: removed + %w[client-eggs client-rice],
      items: [ { client_id: "dinner", name: "Orzo", source_recipe_id: recipes(:one).id } ]
    }

    post api_v1_shopping_list_items_url, params: params, headers: @auth_headers, as: :json
    assert_response :created
    assert_equal %w[Bread Coffee Milk Orzo], list.unchecked.pluck(:name).sort
    assert_equal list.ids.sort, response.parsed_body.pluck("id").sort
    assert shopping_list_items(:checked_eggs).reload.checked_at
    assert shopping_list_items(:other_user_item).reload

    # The first response got lost and someone already bought the orzo.
    orzo = list.find_by!(client_id: "dinner")
    orzo.update!(checked_at: Time.current)
    post api_v1_shopping_list_items_url, params: params, headers: @auth_headers, as: :json
    assert_response :created
    assert orzo.reload.checked_at
    assert_equal %w[Bread Coffee Milk], list.unchecked.pluck(:name).sort
  end

  test "a rejected recipe addition keeps the entire existing list" do
    before = ShoppingListItem.ids.sort
    post api_v1_shopping_list_items_url, headers: @auth_headers, as: :json, params: {
      remove_client_ids: %w[client-milk client-bread],
      items: [ { client_id: "good", name: "Orzo" }, { client_id: "bad", name: "" } ]
    }
    assert_response :unprocessable_entity
    assert_equal before, ShoppingListItem.ids.sort

    post api_v1_shopping_list_items_url, headers: @auth_headers, as: :json, params: {
      remove_client_ids: %w[client-milk], items: [ { client_id: "good", name: "Orzo" }, "broken" ]
    }
    assert_response :bad_request
    assert_equal before, ShoppingListItem.ids.sort
  end

  test "an old blanket clear or malformed review cannot silently replace groceries" do
    before = ShoppingListItem.ids.sort
    [ { clear_existing: true }, { remove_client_ids: "client-milk" }, { remove_client_ids: [ "" ] } ].each do |request|
      post api_v1_shopping_list_items_url, headers: @auth_headers, as: :json,
        params: request.merge(items: [ { client_id: "new", name: "Orzo" } ])

      assert_response :unprocessable_entity
      assert_equal before, ShoppingListItem.ids.sort
    end
  end

  test "upsert items validates source_recipe_id against cookbook" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)

    personal_recipe = recipes(:one)

    post api_v1_shopping_list_items_url,
      params: { item: { client_id: "cross-1", name: "Cross Item", source_recipe_id: personal_recipe.id } },
      headers: @auth_headers.merge("X-Cookbook-Id" => shared.id.to_s),
      as: :json

    assert_response :unprocessable_entity
    assert_equal "Recipe not found", response.parsed_body["error"]
  end

  # ===================
  # UPDATE
  # ===================

  test "update checks and unchecks item and records cooked_at when checking off a recipe item" do
    recipe = recipes(:one)
    item = cookbooks(:one_personal).shopping_list_items.create!(
      client_id: "cooked-1", name: "Pancetta", source_recipe_id: recipe.id, user: @user
    )

    patch api_v1_shopping_list_item_url(item),
      params: { checked: true },
      headers: @auth_headers,
      as: :json

    assert_response :success
    assert_not_nil response.parsed_body["checked_at"]
    engagement = RecipeEngagement.find_by(user_id: @user.id, recipe_id: recipe.id)
    assert_not_nil engagement&.cooked_at

    patch api_v1_shopping_list_item_url(item),
      params: { checked: false },
      headers: @auth_headers,
      as: :json

    assert_response :success
    assert_nil response.parsed_body["checked_at"]
  end

  test "update returns 404 for other user's item" do
    other_item = shopping_list_items(:other_user_item)

    patch api_v1_shopping_list_item_url(other_item),
      params: { checked: true },
      headers: @auth_headers,
      as: :json

    assert_response :not_found
  end

  test "item update succeeds even if engagement recording fails" do
    recipe = recipes(:one)
    item = cookbooks(:one_personal).shopping_list_items.create!(
      client_id: "cooked-resilient", name: "Pancetta", source_recipe_id: recipe.id, user: @user
    )

    RecipeEngagement.stub :mark_cooked!, proc { raise StandardError, "Engagement failed" } do
      patch api_v1_shopping_list_item_url(item),
            params: { checked: true }, headers: @auth_headers, as: :json

      assert_response :success
      assert_not_nil response.parsed_body["checked_at"]
      item.reload
      assert_not_nil item.checked_at
    end
  end

  test "checking off an item with a cross-cookbook source_recipe does not record cooked_at" do
    other_recipe = recipes(:two)
    item = cookbooks(:one_personal).shopping_list_items.create!(
      client_id: "cross-cooked-1", name: "Curry Paste", source_recipe_id: other_recipe.id, user: @user
    )

    patch api_v1_shopping_list_item_url(item),
          params: { checked: true }, headers: @auth_headers, as: :json

    assert_response :success
    assert_nil RecipeEngagement.find_by(user_id: @user.id, recipe_id: other_recipe.id)
  end

  # ===================
  # DESTROY
  # ===================

  test "destroy returns 204 on success" do
    item = shopping_list_items(:unchecked_milk)

    delete api_v1_shopping_list_item_url(item), headers: @auth_headers, as: :json

    assert_response :no_content
    assert_nil ShoppingListItem.find_by(id: item.id)
  end

  test "destroy returns 404 for other user's item" do
    other_item = shopping_list_items(:other_user_item)

    delete api_v1_shopping_list_item_url(other_item), headers: @auth_headers, as: :json

    assert_response :not_found
    assert ShoppingListItem.exists?(other_item.id)
  end
end
