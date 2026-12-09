require "test_helper"

module RecipeImporters
  class JsonLdExtractorTest < ActiveSupport::TestCase
    test "extracts recipe fields and decodes HTML entities" do
      html = build_html_with_json_ld({
        "@type" => "Recipe",
        "name" => "Easy &amp; Cheesy Cookies",
        "recipeIngredient" => [ "2 cups flour", "Kosher salt &amp; pepper" ],
        "recipeInstructions" => [ "Mix ingredients", { "@type" => "HowToStep", "text" => "Bake &amp; cool" } ],
        "prepTime" => "PT15M",
        "cookTime" => "PT30M",
        "recipeYield" => "24 cookies",
        "description" => "Quick &amp; cozy"
      })

      result = JsonLdExtractor.new(html, "https://example.com/cookies").extract

      assert result.success?
      assert_equal "Easy & Cheesy Cookies", result.recipe_attributes[:name]
      assert_equal [ "2 cups flour", "Kosher salt & pepper" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
      assert_equal [ "Mix ingredients", "Bake & cool" ], result.recipe_attributes[:instructions]
      assert_equal 15, result.recipe_attributes[:prep_time]
      assert_equal 30, result.recipe_attributes[:cook_time]
      assert_equal 24, result.recipe_attributes[:servings]
      assert_equal "Quick & cozy", result.recipe_attributes[:notes]
      assert_equal "https://example.com/cookies", result.recipe_attributes[:source_url]
    end

    test "discovers recipes across JSON-LD wrappers, @type formats, and multiple scripts" do
      wrappers = {
        "https schema.org @type" => { "@type" => "https://schema.org/Recipe", "name" => "HTTPS Recipe" },
        "http schema.org @type" => { "@type" => "http://schema.org/Recipe", "name" => "HTTP Recipe" },
        "array @type" => { "@type" => [ "Recipe", "HowTo" ], "name" => "Array Type" },
        "array URL @type" => { "@type" => [ "https://schema.org/Recipe", "https://schema.org/HowTo" ], "name" => "Array URL" },
        "mainEntity" => { "@type" => "WebPage", "mainEntity" => { "@type" => "https://schema.org/Recipe", "name" => "Main Entity" } },
        "mainEntityOfPage" => { "@type" => "WebPage", "mainEntityOfPage" => { "@type" => "Recipe", "name" => "Main Entity Of Page" } },
        "@graph" => {
          "@context" => "https://schema.org",
          "@graph" => [ { "@type" => "WebPage", "name" => "Page" }, { "@type" => "Recipe", "name" => "Lasagna" } ]
        }
      }

      wrappers.each do |label, data|
        result = JsonLdExtractor.new(build_html_with_json_ld(data), "https://example.com").extract
        assert result.success?, "Expected #{label} to succeed"
        assert_not_empty result.recipe_attributes[:name], "Expected name for #{label}"
      end

      multi_script_html = <<~HTML
        <html><head>
          <script type="application/ld+json">{"@type": "WebSite", "name": "Blog"}</script>
          <script type="application/ld+json">{"@type": "Recipe", "name": "Found It"}</script>
        </head><body></body></html>
      HTML

      result = JsonLdExtractor.new(multi_script_html, "https://example.com").extract
      assert result.success?
      assert_equal "Found It", result.recipe_attributes[:name]
    end

    test "returns failure when JSON-LD is missing, invalid, non-Recipe, or unnamed" do
      no_json_ld = JsonLdExtractor.new("<html><body><h1>No recipe</h1></body></html>", "https://example.com").extract
      assert_not no_json_ld.success?
      assert_match(/no json-ld/i, no_json_ld.error)

      invalid_cases = [
        build_html_with_json_ld({ "@type" => "Article", "name" => "Blog Post" }),
        build_html_with_json_ld({ "@type" => "Recipe", "recipeIngredient" => [ "Flour" ] }),
        '<html><head><script type="application/ld+json">{ invalid json</script></head></html>'
      ]

      invalid_cases.each do |html|
        assert_not JsonLdExtractor.new(html, "https://example.com").extract.success?
      end
    end

    test "extracts from direct JSON-LD strings and ignores invalid or XSS blocks" do
      json_ld_strings = [
        "</script><script>alert(1)</script>",
        "{ invalid json",
        JSON.generate({
          "@type" => "Recipe",
          "name" => "Direct JSON-LD Recipe",
          "recipeIngredient" => [ "1 cup flour" ],
          "recipeInstructions" => [ "Mix" ]
        })
      ]

      result = JsonLdExtractor.new("", "https://example.com").extract_from_json_ld_strings(json_ld_strings)

      assert result.success?
      assert_equal "Direct JSON-LD Recipe", result.recipe_attributes[:name]
      assert_equal [ "1 cup flour" ], result.recipe_attributes[:ingredients].map { |i| i[:raw] }
      assert_equal [ "Mix" ], result.recipe_attributes[:instructions]
    end

    test "parses ISO 8601 durations" do
      cases = {
        "PT2H" => 120,
        "PT1H30M" => 90,
        "P1D" => 1440,
        "PT45S" => 1,
        "P1DT2H30M" => 1590,
        "PT1H30M45S" => 91,
        "30 minutes" => nil,
        nil => nil
      }

      cases.each do |raw_duration, expected_minutes|
        data = { "@type" => "Recipe", "name" => "Duration Test" }
        data["cookTime"] = raw_duration if raw_duration

        result = JsonLdExtractor.new(build_html_with_json_ld(data), "https://example.com").extract
        if expected_minutes.nil?
          assert_nil result.recipe_attributes[:cook_time], "Expected nil for #{raw_duration.inspect}"
        else
          assert_equal expected_minutes, result.recipe_attributes[:cook_time], "Mismatch for #{raw_duration}"
        end
      end
    end

    test "extracts instructions across supported Schema.org formats" do
      cases = [
        [ "Just one instruction", [ "Just one instruction" ] ],
        [ [ "Plain step", { "@type" => "HowToStep", "text" => "Object step" } ], [ "Plain step", "Object step" ] ],
        [
          [ { "@type" => "HowToSection", "name" => "Prep", "itemListElement" => [
            { "@type" => "HowToStep", "text" => "Prep 1" },
            { "@type" => "HowToStep", "text" => "Prep 2" }
          ] } ],
          [ "Prep 1", "Prep 2" ]
        ],
        [
          { "@type" => "ItemList", "itemListElement" => [
            { "@type" => "ListItem", "position" => 1, "item" => "String item" },
            { "@type" => "ListItem", "position" => 2, "item" => { "@type" => "HowToStep", "text" => "Nested step" } },
            { "@type" => "ListItem", "position" => 3, "name" => "Name fallback" }
          ] },
          [ "String item", "Nested step", "Name fallback" ]
        ]
      ]

      cases.each do |raw_instructions, expected|
        html = build_html_with_json_ld({ "@type" => "Recipe", "name" => "Steps", "recipeInstructions" => raw_instructions })
        result = JsonLdExtractor.new(html, "https://example.com").extract
        assert_equal expected, result.recipe_attributes[:instructions]
      end
    end

    test "parses servings, legacy ingredients key, whitespace normalization, and image formats" do
      { "4" => 4, "Makes about 24 cookies" => 24, [ "6 servings", "6" ] => 6 }.each do |yield_val, expected|
        html = build_html_with_json_ld({ "@type" => "Recipe", "name" => "Yield", "recipeYield" => yield_val })
        assert_equal expected, JsonLdExtractor.new(html, "https://example.com").extract.recipe_attributes[:servings]
      end

      cleaned = JsonLdExtractor.new(
        build_html_with_json_ld({ "@type" => "Recipe", "name" => "Clean", "recipeIngredient" => [ "  2 cups flour  ", "", "  ", "\n1 egg\n" ] }),
        "https://example.com"
      ).extract
      assert_equal [ "2 cups flour", "1 egg" ], cleaned.recipe_attributes[:ingredients].map { |i| i[:raw] }

      legacy = JsonLdExtractor.new(
        build_html_with_json_ld({ "@type" => "Recipe", "name" => "Legacy", "ingredients" => [ "1 cup flour" ] }),
        "https://example.com"
      ).extract
      assert_equal [ "1 cup flour" ], legacy.recipe_attributes[:ingredients].map { |i| i[:raw] }

      image_cases = [
        [ "https://example.com/a.jpg", "https://example.com/a.jpg" ],
        [ [ "https://example.com/1.jpg", "https://example.com/2.jpg" ], "https://example.com/1.jpg" ],
        [ { "@type" => "ImageObject", "url" => "https://example.com/obj.jpg" }, "https://example.com/obj.jpg" ],
        [ [ { "@type" => "ImageObject", "url" => "https://example.com/arr.jpg" } ], "https://example.com/arr.jpg" ],
        [ nil, nil ]
      ]

      image_cases.each do |image_value, expected_url|
        data = { "@type" => "Recipe", "name" => "Photo" }
        data["image"] = image_value if image_value
        result = JsonLdExtractor.new(build_html_with_json_ld(data), "https://example.com").extract
        if expected_url.nil?
          assert_nil result.cover_image_url
        else
          assert_equal expected_url, result.cover_image_url
        end
      end
    end

    private

    def build_html_with_json_ld(data)
      %(<html><head><script type="application/ld+json">#{JSON.generate(data)}</script></head><body></body></html>)
    end
  end
end
