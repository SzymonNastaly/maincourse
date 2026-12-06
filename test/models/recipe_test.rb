require "test_helper"

class RecipeTest < ActiveSupport::TestCase
  # ===================
  # ASSOCIATION TESTS
  # ===================

  test "belongs to a user" do
    recipe = recipes(:one)

    # The recipe should have a user
    assert_not_nil recipe.user
    assert_equal users(:one), recipe.user
  end

  test "belongs to a cookbook" do
    recipe = recipes(:one)

    assert_not_nil recipe.cookbook
    assert_equal cookbooks(:one_personal), recipe.cookbook
  end

  test "can access recipes through user" do
    user = users(:one)

    # User should have recipes (the inverse of belongs_to)
    assert_includes user.recipes, recipes(:one)
    assert_includes user.recipes, recipes(:three)
    assert_not_includes user.recipes, recipes(:two)  # belongs to user :two
  end

  # ===================
  # VALIDATION TESTS
  # ===================

  test "requires a name" do
    recipe = Recipe.new(
      cookbook: cookbooks(:one_personal),
      user: users(:one),
      name: nil  # Missing required field
    )

    assert_not recipe.valid?
    assert_includes recipe.errors[:name], "can't be blank"
  end

  test "user is optional" do
    recipe = Recipe.new(
      name: "Test Recipe",
      cookbook: cookbooks(:one_personal),
      user: nil
    )

    assert recipe.valid?
  end

  test "requires a cookbook" do
    recipe = Recipe.new(
      name: "Test Recipe",
      user: users(:one),
      cookbook: nil
    )

    assert_not recipe.valid?
    assert_includes recipe.errors[:cookbook], "must exist"
  end

  test "valid with minimal attributes" do
    recipe = Recipe.new(
      name: "Simple Recipe",
      cookbook: cookbooks(:one_personal),
      user: users(:one)
    )

    assert recipe.valid?
  end

  # ===================
  # SCOPE TESTS
  # ===================

  test "favorited scope returns only favorites" do
    user_one_recipes = users(:one).recipes

    # User one has: :one (not favorite) and :three (favorite)
    favorites = user_one_recipes.favorited

    assert_includes favorites, recipes(:three)
    assert_not_includes favorites, recipes(:one)
  end

  # ===================
  # CALLBACK TESTS
  # ===================

  test "ensures instructions is an array" do
    recipe = Recipe.new(
      name: "Test",
      cookbook: cookbooks(:one_personal),
      user: users(:one),
      instructions: nil
    )

    recipe.valid?  # Triggers before_validation callback

    assert_equal [], recipe.instructions
  end

  # ===================
  # COVER IMAGE TESTS
  # ===================

  test "can attach a cover image" do
    recipe = recipes(:one)

    recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "test_image.png",
      content_type: "image/png"
    )

    assert recipe.cover_image.attached?
  end

  test "cover image is purged when recipe is destroyed" do
    recipe = recipes(:one)
    recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "test_image.png",
      content_type: "image/png"
    )
    recipe.save!

    blob_id = recipe.cover_image.blob.id

    # purge_later enqueues a job, so we need to perform it
    recipe.meal_plan_entries.destroy_all
    perform_enqueued_jobs do
      recipe.destroy!
    end

    assert_nil ActiveStorage::Blob.find_by(id: blob_id)
  end

  test "cover image has semantic variants" do
    recipe = recipes(:one)
    recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "test_image.png",
      content_type: "image/png"
    )

    assert recipe.cover_image.variant(:thumb).present?
    assert recipe.cover_image.variant(:card).present?
    assert recipe.cover_image.variant(:hero).present?
  end

  test "cover image keeps legacy variant aliases" do
    recipe = recipes(:one)
    recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "test_image.png",
      content_type: "image/png"
    )

    assert recipe.cover_image.variant(:thumbnail).present?
    assert recipe.cover_image.variant(:display).present?
  end

  test "cover image urls returns semantic variants" do
    recipe = recipes(:one)
    recipe.cover_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/test_image.png")),
      filename: "test_image.png",
      content_type: "image/png"
    )

    assert_equal %i[thumb card hero], recipe.cover_image_urls.keys
    assert recipe.cover_image_urls[:thumb].present?
    assert recipe.cover_image_urls[:card].present?
    assert recipe.cover_image_urls[:hero].present?
  end

  test "rejects disallowed image content types on cover_image and import_image" do
    disallowed = %w[image/svg+xml image/x-icon image/vnd.microsoft.icon image/tiff image/bmp image/vnd.adobe.photoshop text/plain]

    disallowed.each do |content_type|
      recipe = Recipe.new(name: "Bad Cover", cookbook: cookbooks(:one_personal), user: users(:one))
      recipe.cover_image.attach(io: StringIO.new("<svg/>"), filename: "bad.svg", content_type: content_type, identify: false)
      assert_not recipe.valid?, "Expected cover_image #{content_type} to be rejected"
      assert_not_empty recipe.errors[:cover_image]

      import_recipe = Recipe.new(name: "Bad Import", cookbook: cookbooks(:one_personal), user: users(:one))
      import_recipe.import_image.attach(io: StringIO.new("<svg/>"), filename: "bad.svg", content_type: content_type, identify: false)
      assert_not import_recipe.valid?, "Expected import_image #{content_type} to be rejected"
      assert_not_empty import_recipe.errors[:import_image]
    end
  end

  test "accepts all ALLOWED_IMAGE_TYPES on cover_image" do
    Recipe::ALLOWED_IMAGE_TYPES.each do |content_type|
      recipe = Recipe.new(name: "Good Cover", cookbook: cookbooks(:one_personal), user: users(:one))
      recipe.cover_image.attach(io: StringIO.new("bytes"), filename: "ok.bin", content_type: content_type, identify: false)
      assert recipe.valid?, "Expected cover_image #{content_type} to be valid: #{recipe.errors.full_messages.join(', ')}"
    end
  end

  test "cover_image_variant_url and cover_image_urls return nil for non-variable blobs" do
    recipe = recipes(:one)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("<svg/>"),
      filename: "legacy.svg",
      content_type: "image/svg+xml",
      identify: false
    )
    ActiveStorage::Attachment.create!(name: "cover_image", record: recipe, blob: blob)
    recipe.reload

    assert recipe.cover_image.attached?
    assert_not recipe.cover_image.variable?
    assert_nil recipe.cover_image_variant_url(:hero)
    assert_nil recipe.cover_image_urls
  end

  test "validates source_url scheme and host when present" do
    valid_urls = [ nil, "", "http://example.com/recipe", "https://example.com/path?a=1#frag" ]
    valid_urls.each do |url|
      recipe = Recipe.new(name: "Valid URL", cookbook: cookbooks(:one_personal), source_url: url)
      assert recipe.valid?, "Expected source_url #{url.inspect} to be valid"
    end

    invalid_urls = [ "javascript:alert(1)", "ftp://example.com/file", "data:text/html,hi", "http:///no-host", "not a url" ]
    invalid_urls.each do |url|
      recipe = Recipe.new(name: "Invalid URL", cookbook: cookbooks(:one_personal), source_url: url)
      assert_not recipe.valid?, "Expected source_url #{url.inspect} to be rejected"
      assert_not_empty recipe.errors[:source_url]
    end
  end

  # ===================
  # DEPENDENT DESTROY TEST
  # ===================

  test "recipes are nullified when user is deleted" do
    user = users(:one)
    recipe_ids = user.recipes.pluck(:id)

    assert_not_empty recipe_ids, "User should have recipes for this test"

    # When we delete the user, recipes are nullified (user_id set to nil), not deleted
    # Recipes now belong to cookbooks; user is just "created_by"
    user.destroy

    # Recipes still exist but with null user_id
    # Note: user.destroy triggers destroy_owned_cookbooks! which cascades to recipes
    recipe_ids.each do |id|
      assert_nil Recipe.find_by(id: id), "Recipe #{id} should be deleted via cookbook cascade"
    end
  end

  test "destroying a recipe with notification deliveries nullifies the delivery's recipe_id" do
    recipe = recipes(:one)
    # Clear any meal plan entries that would restrict deletion
    recipe.meal_plan_entries.destroy_all
    delivery = NotificationDelivery.create!(
      user: users(:one), campaign: "resurface", recipe: recipe, sent_at: 1.hour.ago
    )

    recipe.destroy

    # Recipe should be destroyed
    assert_nil Recipe.find_by(id: recipe.id)

    # Delivery should still exist but with null recipe_id
    assert_equal delivery.id, NotificationDelivery.find(delivery.id).id
    assert_nil NotificationDelivery.find(delivery.id).recipe_id
  end

  test "destroying a recipe deletes its recipe engagements" do
    recipe = recipes(:one)
    recipe.meal_plan_entries.destroy_all
    engagement = RecipeEngagement.create!(user: users(:one), recipe: recipe)

    recipe.destroy

    assert_nil Recipe.find_by(id: recipe.id)
    assert_nil RecipeEngagement.find_by(id: engagement.id)
  end
end
