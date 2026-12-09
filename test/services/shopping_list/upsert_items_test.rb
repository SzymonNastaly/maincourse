require "test_helper"

class ShoppingList::UpsertItemsTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
  end

  test "returns error when items are empty" do
    result = ShoppingList::UpsertItems.new(user: @user, cookbook: @cookbook, items: []).call

    assert_not result.success?
    assert_equal [ { client_id: nil, error: "No items provided" } ], result.errors
    assert_equal [], result.items
  end

  test "creates items, rejects cross-cookbook source_recipe_id, and rolls back on invalid item" do
    recipe = recipes(:one)
    created = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [
        { client_id: "client-1", name: "Milk", source_recipe_id: recipe.id, details: "1L" },
        { client_id: "no-recipe", name: "Butter", details: "   " }
      ]
    ).call

    assert created.success?
    assert_equal 2, created.items.size
    assert_equal recipe.id, created.items.first.source_recipe_id
    assert_equal "1L", created.items.first.details
    assert_nil created.items.second.source_recipe_id
    assert_nil created.items.second.details

    cross_cookbook = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "client-2", name: "Bread", source_recipe_id: recipes(:two).id } ]
    ).call
    assert_not cross_cookbook.success?
    assert_equal "Recipe not found", cross_cookbook.errors.first[:error]

    assert_no_difference "ShoppingListItem.count" do
      rolled_back = ShoppingList::UpsertItems.new(
        user: @user,
        cookbook: @cookbook,
        items: [ { client_id: "valid-1", name: "Flour" }, { client_id: "", name: "" } ]
      ).call
      assert_not rolled_back.success?
      assert_equal [], rolled_back.items
      assert_equal "client_id and name are required", rolled_back.errors.first[:error]
    end
  end

  test "clear_existing replaces list and rolls back on invalid item" do
    existing_ids = @cookbook.shopping_list_items.ids

    failed = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "fresh-1", name: "Fresh milk" }, { client_id: "", name: "" } ],
      clear_existing: true
    ).call

    assert_not failed.success?
    assert_equal existing_ids.sort, @cookbook.shopping_list_items.reload.ids.sort

    replaced = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "fresh-1", name: "Fresh milk" } ],
      clear_existing: true
    ).call

    assert replaced.success?
    assert_equal [ "Fresh milk" ], @cookbook.shopping_list_items.reload.pluck(:name)
  end

  test "upserts by client_id updating and clearing checked_at and details" do
    existing = ShoppingListItem.create!(
      cookbook: @cookbook,
      user: @user,
      client_id: "client-3",
      name: "Old Name",
      details: "old",
      checked_at: nil
    )

    checked_time = Time.current
    updated = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "client-3", name: "New Name", details: "new", checked_at: checked_time } ]
    ).call

    assert updated.success?
    assert_equal existing.id, updated.items.sole.id
    assert_equal "New Name", updated.items.sole.name
    assert_equal "new", updated.items.sole.details
    assert_equal checked_time.to_i, updated.items.sole.checked_at.to_i

    cleared = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "client-3", name: "New Name", details: nil, checked_at: "" } ]
    ).call

    assert cleared.success?
    assert_equal existing.id, cleared.items.sole.id
    assert_nil cleared.items.sole.details
    assert_nil cleared.items.sole.checked_at
  end

  test "recovers from a real unique violation inside the batch transaction" do
    service = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "racing-client", name: "Eggs" } ]
    )
    original_save = ShoppingListItem.instance_method(:save)
    raced = false

    # Another request inserts the row after this one's lookup and uniqueness validation.
    service.define_singleton_method(:assign) do |item, *args|
      super(item, *args)
      ShoppingListItem.insert!(item.attributes.except("id", "created_at", "updated_at")) unless raced
    end

    ShoppingListItem.define_method(:save) do |*args, **kwargs|
      if !raced && new_record?
        raced = true
        original_save.bind(self).call(validate: false)
      else
        original_save.bind(self).call(*args, **kwargs)
      end
    end

    result = service.call

    assert result.success?
    assert_equal "Eggs", result.items.first.name
    assert_equal 1, @cookbook.shopping_list_items.where(client_id: "racing-client").count
  ensure
    ShoppingListItem.define_method(:save, original_save)
  end

  test "returns error when recipe is deleted between validation and save" do
    recipe = @cookbook.recipes.create!(name: "Temp Recipe", user: @user)
    original_save = ShoppingListItem.instance_method(:save)
    raised = false

    ShoppingListItem.define_method(:save) do |*args, **kwargs|
      if !raised && source_recipe_id.present?
        raised = true
        raise ActiveRecord::InvalidForeignKey, "FK violation"
      end
      original_save.bind(self).call(*args, **kwargs)
    end

    result = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "fk-race", name: "Ingredient", source_recipe_id: recipe.id } ]
    ).call

    assert_not result.success?
    assert_equal "Recipe not found", result.errors.first[:error]
  ensure
    ShoppingListItem.define_method(:save, original_save)
  end

  test "category hints apply to new items but never overwrite on replay" do
    items = [ { client_id: "oat", name: "Hafermilch", category: "beverages", canonical_name: "oat milk" } ]
    item = ShoppingList::UpsertItems.new(user: @user, cookbook: @cookbook, items: items).call.items.first
    assert_equal "beverages", item.category
    assert_equal "oat milk", item.canonical_name

    item.update_columns(category: "dairy_eggs", enrichment_version: Llm::IngredientInstructions::VERSION)
    ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ items.first.merge(category: "other", details: "1 l", checked_at: Time.current) ]
    ).call

    assert_equal "dairy_eggs", item.reload.category
    assert item.checked_at.present?
  end

  test "a batch of new items queues a single enrichment job" do
    items = %w[Yuzu Kumquat Rambutan].map { |name| { client_id: name, name: name } }

    assert_enqueued_jobs 1, only: EnrichShoppingListItemsJob do
      ShoppingList::UpsertItems.new(user: @user, cookbook: @cookbook, items: items).call
    end
  end

  test "enforces batch size and field length bounds while ignoring oversized hints" do
    existing_ids = @cookbook.shopping_list_items.ids
    too_many = (1..(ShoppingList::UpsertItems::MAX_ITEMS_PER_REQUEST + 1)).map { |i| { client_id: "cap-#{i}", name: "Item #{i}" } }

    assert_no_enqueued_jobs only: EnrichShoppingListItemsJob do
      result = ShoppingList::UpsertItems.new(user: @user, cookbook: @cookbook, items: too_many, clear_existing: true).call
      assert_not result.success?
      assert_equal "Too many items (maximum is #{ShoppingList::UpsertItems::MAX_ITEMS_PER_REQUEST})", result.errors.first[:error]
    end
    assert_equal existing_ids.sort, @cookbook.shopping_list_items.reload.ids.sort

    [
      [ { client_id: "c" * (ShoppingList::UpsertItems::MAX_CLIENT_ID_LENGTH + 10), name: "Milk" }, /client_id is too long/ ],
      [ { client_id: "len-name", name: "n" * (ShoppingList::UpsertItems::MAX_NAME_LENGTH + 10) }, /name is too long/ ],
      [ { client_id: "len-details", name: "Milk", details: "d" * (ShoppingList::UpsertItems::MAX_DETAILS_LENGTH + 10) }, /details is too long/ ]
    ].each do |bad_item, expected_pattern|
      assert_no_difference "ShoppingListItem.count" do
        result = ShoppingList::UpsertItems.new(
          user: @user,
          cookbook: @cookbook,
          items: [ { client_id: "good-item", name: "Bread" }, bad_item ]
        ).call
        assert_not result.success?
        assert_match expected_pattern, result.errors.first[:error]
        assert_operator result.errors.first[:client_id].to_s.length, :<=, ShoppingList::UpsertItems::MAX_CLIENT_ID_LENGTH
      end
    end

    huge_hint = "a" * (ShoppingList::UpsertItems::MAX_NAME_LENGTH + 50)
    hint_result = ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "hint-big", name: "Milk", category: huge_hint, canonical_name: huge_hint } ]
    ).call
    assert hint_result.success?
  end

  test "records engagement timestamps for recipe items and skips non-recipe items" do
    assert_no_difference "RecipeEngagement.count" do
      ShoppingList::UpsertItems.new(user: @user, cookbook: @cookbook, items: [ { client_id: "eng-none", name: "Salt" } ]).call
    end

    recipe = recipes(:one)
    ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "eng-1", name: "Pancetta", source_recipe_id: recipe.id } ]
    ).call
    engagement = RecipeEngagement.find_by!(user_id: @user.id, recipe_id: recipe.id)
    assert_not_nil engagement.added_to_list_at
    assert_nil engagement.cooked_at

    ShoppingList::UpsertItems.new(
      user: @user,
      cookbook: @cookbook,
      items: [ { client_id: "eng-1", name: "Pancetta", source_recipe_id: recipe.id, checked_at: Time.current } ]
    ).call
    assert_not_nil engagement.reload.cooked_at
  end

  test "item upsert succeeds even if engagement recording fails" do
    recipe = recipes(:one)

    RecipeEngagement.stub :mark_added_to_list!, proc { raise StandardError, "Engagement failed" } do
      result = ShoppingList::UpsertItems.new(
        user: @user,
        cookbook: @cookbook,
        items: [ { client_id: "resilient-1", name: "Pancetta", source_recipe_id: recipe.id } ]
      ).call

      assert result.success?
      assert_equal "Pancetta", result.items.sole.name
      assert_equal recipe.id, result.items.sole.source_recipe_id
    end
  end
end
