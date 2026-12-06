module McpServer
  module Tools
    class AddToShoppingList < Tool
      tool_name "add_to_shopping_list"
      title "Add to shopping list"
      description "Adds a recipe's ingredients, free-form items, or both to a cookbook's shopping list. " \
        "A recipe's ingredients and any free-form items go to the list of the recipe's cookbook. " \
        "Pantry staples such as salt and water are left out unless include_staples is set. " \
        "Items already on the list are refreshed, not duplicated."
      annotations read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false
      input_schema(
        type: "object", additionalProperties: false,
        properties: {
          recipe_id: { type: "integer", minimum: 1, description: "Recipe whose ingredients to add." },
          servings: { type: "integer", minimum: 1, maximum: 100, description: "Scale the recipe's quantities to this many servings." },
          exclude: { type: "array", maxItems: 100, items: { type: "string", maxLength: 200 },
                     description: "Recipe ingredients to leave off, by name." },
          include_staples: { type: "boolean", default: false, description: "Also add pantry staples such as salt and water." },
          items: {
            type: "array", maxItems: 50, description: "Items that are not from a recipe.",
            items: {
              type: "object", additionalProperties: false, required: [ "name" ],
              properties: {
                name: { type: "string", minLength: 1, maxLength: 200 },
                details: { type: "string", maxLength: 200, description: "Quantity or a note, for example \"2 l\"." }
              }
            }
          },
          cookbook: { type: "string", maxLength: 100,
                      description: "Whose list free-form items go to when no recipe_id is given. Defaults to the personal cookbook." }
        }
      )

      def call(recipe_id: nil, servings: nil, exclude: [], include_staples: false, items: [], cookbook: nil)
        raise Refusal.new(:nothing_to_add, "Give a recipe_id, items, or both.") if recipe_id.nil? && items.empty?

        recipe = recipe_id && caller.recipe!(recipe_id)
        if recipe&.pending?
          raise Refusal.new(:recipe_still_importing, "This recipe is still importing. Add it once the import has finished.")
        end
        list = recipe ? recipe_list(recipe, cookbook) : caller.cookbook!(cookbook)

        entries = recipe ? ShoppingList::RecipeItems.for(recipe, servings:) : []
        terms = exclude.map { |name| SearchFold.call(name.strip) }
        kept = entries.reject { |entry| terms.any? { |term| names?(entry, term) } }
        staples = include_staples ? [] : kept.select(&:staple)
        kept -= staples
        not_found = exclude.zip(terms).filter_map { |name, term| name if entries.none? { |entry| names?(entry, term) } }
        # Until ParseRecipeIngredientsJob has read a line it has no amount to scale.
        not_scaled = servings ? kept.reject { |entry| entry.ingredient.enrichment_version } : []

        payload = kept.map { |entry| recipe_item(recipe, entry) } + items.map { |item| free_item(list, item) }
        raise nothing_left(recipe, entries) if payload.empty?

        result = ShoppingList::UpsertItems.new(user: caller.user, cookbook: list, items: payload).call
        unless result.success?
          messages = result.errors.pluck(:error)
          raise Refusal.new(:validation_failed, "Nothing was added: #{messages.to_sentence}.", errors: messages)
        end

        added = payload.map { |item| { name: item[:name], details: item[:details] } }
        skipped = staples.map(&:name)
        ok text(list, added, skipped, not_scaled.map(&:name), servings),
          cookbook: list.display_name, url: list_url, added:, skipped_staples: skipped, not_found:, not_scaled: not_scaled.map(&:name)
      end

      private
        def recipe_list(recipe, cookbook)
          list = recipe.cookbook
          return list if cookbook.blank? || caller.cookbook!(cookbook) == list

          raise Refusal.new(:unknown_cookbook,
            "\"#{recipe.name}\" is in #{list.display_name}, so its ingredients go to the #{list.display_name} shopping list. " \
            "Leave out the cookbook to add them there.", cookbooks: [ list.display_name ])
        end

        def nothing_left(recipe, entries)
          return Refusal.new(:nothing_to_add, "\"#{recipe.name}\" has no ingredients to add.", ingredients: []) if entries.empty?

          names = entries.map(&:name)
          Refusal.new(:nothing_to_add, "Nothing was added: every ingredient of \"#{recipe.name}\" was left out or is a staple. " \
            "Ingredients: #{names.join(", ")}.", ingredients: names)
        end

        # The parsed name, or a whole word of the raw line: before parsing,
        # "lemon" still finds "1 lemon".
        def names?(entry, term)
          SearchFold.call(entry.name) == term ||
            SearchFold.call(entry.ingredient.raw).match?(/(?<![[:alnum:]])#{Regexp.escape(term)}(?![[:alnum:]])/)
        end

        # The client_id is derived from what the item is, so a repeated call
        # updates the same rows instead of adding them again.
        def recipe_item(recipe, entry)
          { name: entry.name, details: entry.details.presence, source_recipe_id: recipe.id,
            client_id: client_id("recipe", recipe.id, entry.ingredient.id) }
        end

        def free_item(list, item)
          name = item[:name].strip
          { name:, details: item[:details].presence, client_id: client_id("item", list.id, SearchFold.call(name)) }
        end

        def client_id(*parts)
          "mcp-#{Digest::SHA256.hexdigest(parts.join("/"))[0, 32]}"
        end

        def list_url
          Rails.application.routes.url_helpers.shopping_list_items_url(**AuthorizationServer.url_options)
        end

        def text(list, added, skipped, not_scaled, servings)
          names = added.map { |item| item[:details] ? "#{item[:name]} (#{item[:details]})" : item[:name] }
          [ "Added #{added.size} #{"item".pluralize(added.size)} to the #{list.display_name} shopping list: #{names.join(", ")}.",
            ("Left out staples: #{skipped.join(", ")}." if skipped.any?),
            ("Not scaled to #{servings} servings, because MainCourse has not read their quantities yet: #{not_scaled.join(", ")}." if not_scaled.any?),
            list_url ].compact.join(" ")
        end
    end
  end
end
