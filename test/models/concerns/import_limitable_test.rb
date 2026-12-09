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

  test "within_import_limit raises at the limit, says when allowance resets, and bypasses for pro" do
    travel_to Time.zone.local(2026, 11, 29, 12) do
      create_import_events_up_to_limit(@user)
      error = assert_raises(ImportLimitable::LimitReached) do
        @user.within_import_limit { flunk "must not run at the limit" }
      end

      assert_equal 15, error.limit
      assert_equal Date.new(2026, 12, 1), error.resets_on

      @user.update!(pro: true)
      recipe = @user.within_import_limit { @cookbook.recipes.create!(name: "Pro Import", user: @user) }
      assert_equal "Pro Import", recipe.name
    end
  end

  test "within_import_limit returns an existing record at the limit without using a slot" do
    create_import_events_up_to_limit(@user)
    existing = @cookbook.recipes.last

    result = assert_no_difference -> { @user.monthly_import_count } do
      @user.within_import_limit(existing: -> { existing }) { flunk "must not create" }
    end

    assert_equal existing, result
  end

  private

  def create_import_events_up_to_limit(user)
    needed = User::FREE_MONTHLY_IMPORT_LIMIT - user.monthly_import_count
    needed.times { user.recipe_import_events.create!(source_type: "url") }
  end
end
