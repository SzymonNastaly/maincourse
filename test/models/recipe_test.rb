require "test_helper"

class RecipeTest < ActiveSupport::TestCase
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

  test "destroying a recipe with notification deliveries nullifies the delivery's recipe_id" do
    recipe = recipes(:one)
    recipe.meal_plan_entries.destroy_all
    delivery = NotificationDelivery.create!(
      user: users(:one), campaign: "resurface", recipe: recipe, sent_at: 1.hour.ago
    )

    recipe.destroy

    assert_nil Recipe.find_by(id: recipe.id)
    assert_equal delivery.id, NotificationDelivery.find(delivery.id).id
    assert_nil NotificationDelivery.find(delivery.id).recipe_id
  end
end
