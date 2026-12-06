require "test_helper"

class RecipeImportEventTest < ActiveSupport::TestCase
  test "validates source_type inclusion" do
    user = users(:one)

    RecipeImportEvent::SOURCE_TYPES.each do |source_type|
      event = RecipeImportEvent.new(user: user, source_type: source_type)
      assert event.valid?, "expected #{source_type} to be valid"
    end

    invalid = RecipeImportEvent.new(user: user, source_type: "unknown")
    assert_not invalid.valid?
    assert invalid.errors.of_kind?(:source_type, :inclusion)
  end

  test "deleting recipe nullifies recipe_id without deleting the import event" do
    user = users(:one)
    recipe = cookbooks(:one_personal).recipes.create!(name: "Temp", user: user)
    event = user.recipe_import_events.create!(recipe: recipe, source_type: "url")

    recipe.destroy!

    assert RecipeImportEvent.exists?(event.id)
    assert_nil event.reload.recipe_id
  end
end
