require "test_helper"

class ImportLimitableTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
  end

  test "monthly_import_count counts import events created this month" do
    @user.recipe_import_events.create!(source_type: "url", created_at: 2.months.ago)
    @user.recipe_import_events.create!(source_type: "url")
    @user.recipe_import_events.create!(source_type: "image")

    assert_equal 2, @user.monthly_import_count
  end

  test "monthly_import_count does not change when an imported recipe is deleted or fails" do
    recipe = @cookbook.recipes.create!(name: "Imported", import_status: :completed, user: @user)
    event = @user.recipe_import_events.create!(recipe: recipe, source_type: "url")

    assert_equal 1, @user.monthly_import_count

    recipe.update!(import_status: :failed)
    assert_equal 1, @user.monthly_import_count

    recipe.destroy!
    assert_nil event.reload.recipe_id
    assert_equal 1, @user.monthly_import_count
  end

  test "monthly_import_count ignores manual and starter recipes without import events" do
    count_before = @user.monthly_import_count
    @cookbook.recipes.create!(name: "Manual", import_status: :completed, user: @user)
    @cookbook.recipes.create!(
      name: "Starter",
      import_status: :completed,
      starter_recipe_key: "tomato-orzo-v1",
      user: @user
    )

    assert_equal count_before, @user.monthly_import_count
    assert_equal User::FREE_MONTHLY_IMPORT_LIMIT - count_before, @user.remaining_imports
  end

  test "import_limit_reached? returns false when under limit" do
    assert_not @user.import_limit_reached?
  end

  test "import_limit_reached? returns true when at limit" do
    create_import_events_up_to_limit(@user)
    assert @user.import_limit_reached?
  end

  test "import_limit_reached? returns false for pro users regardless of count" do
    @user.update!(pro: true)
    create_import_events_up_to_limit(@user)
    assert_not @user.import_limit_reached?
  end

  test "remaining_imports returns correct count" do
    @user.recipe_import_events.create!(source_type: "url")

    assert_equal User::FREE_MONTHLY_IMPORT_LIMIT - 1, @user.remaining_imports
  end

  test "remaining_imports returns infinity for pro users" do
    @user.update!(pro: true)
    assert_equal Float::INFINITY, @user.remaining_imports
  end

  test "remaining_imports does not go below zero" do
    create_import_events_up_to_limit(@user)
    @user.recipe_import_events.create!(source_type: "url")
    assert_equal 0, @user.remaining_imports
  end

  private

  def create_import_events_up_to_limit(user)
    needed = User::FREE_MONTHLY_IMPORT_LIMIT - user.monthly_import_count
    needed.times { user.recipe_import_events.create!(source_type: "url") }
  end
end
