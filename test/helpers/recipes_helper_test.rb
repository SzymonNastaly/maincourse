require "test_helper"

class RecipesHelperTest < ActionView::TestCase
  include RecipesHelper

  test "formats durations the way the cards do" do
    assert_equal "35m", format_duration(35)
    assert_equal "1h 25m", format_duration(85)
    assert_equal "4h", format_duration(240)
    assert_equal "", format_duration(0)
    assert_equal "", format_duration(nil)
  end

  test "links an http source and shows the bare host" do
    recipe = Recipe.new(source_url: "https://www.smittenkitchen.com/2026/chicken")

    assert_equal "https://www.smittenkitchen.com/2026/chicken", safe_source_url(recipe)
    assert_equal "smittenkitchen.com", source_domain(recipe)
  end

  test "refuses to link a non-http scheme" do
    [ "javascript:alert(1)", "data:text/html,<script>", "file:///etc/passwd", "not a url at all" ].each do |value|
      recipe = Recipe.new(source_url: value)

      assert_nil safe_source_url(recipe), "#{value} should not be linkable"
      assert_nil source_domain(recipe)
    end
  end

  test "handles a missing source" do
    assert_nil safe_source_url(Recipe.new)
    assert_nil source_domain(Recipe.new)
  end
end
