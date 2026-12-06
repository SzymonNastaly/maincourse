module McpServer
  module Tools
    class SearchRecipes < Tool
      tool_name "search_recipes"
      title "Search recipes"
      description "Searches the user's cookbooks by recipe name, ingredient or step text, ignoring case and accents. " \
        "Without a query it lists the most recently changed recipes."
      annotations read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false
      input_schema(
        type: "object", additionalProperties: false,
        properties: {
          query: { type: "string", maxLength: 200, description: "Words to look for, for example \"leek\" or \"risotto\"." },
          cookbook: { type: "string", maxLength: 100, description: "Limit the search to one cookbook by name." },
          limit: { type: "integer", minimum: 1, maximum: 25, default: 10 }
        }
      )

      def call(query: nil, cookbook: nil, limit: 10)
        found = caller.recipes(cookbook).completed.search(query).order(updated_at: :desc, id: :desc).limit(limit + 1).to_a
        recipes = found.first(limit)
        truncated = found.size > limit

        ok text(query, recipes, truncated), recipes: recipes.map { |recipe| entry(recipe) }, truncated:
      end

      private
        def entry(recipe)
          recipe_summary(recipe).merge(
            total_time_minutes: total_minutes(recipe), servings: recipe.servings, favorite: recipe.favorite
          )
        end

        def text(query, recipes, truncated)
          if recipes.empty?
            return query.present? ? "No recipes match \"#{query}\"." : "There are no recipes in your cookbooks yet."
          end

          heading = if query.blank?
            "Most recently changed recipes:"
          else
            "#{recipes.size} #{"recipe".pluralize(recipes.size)} #{recipes.one? ? "matches" : "match"} \"#{query}\":"
          end
          lines = recipes.each_with_index.map { |recipe, index| "#{index + 1}. #{line(recipe)}" }
          lines << "More recipes match; narrow the query." if truncated
          [ heading, *lines ].join("\n")
        end

        def line(recipe)
          details = [ recipe.cookbook.display_name ]
          details << duration_text(total_minutes(recipe)) if total_minutes(recipe)
          details << "serves #{recipe.servings}" if recipe.servings
          "#{recipe.name} (#{details.join(", ")}), id #{recipe.id}"
        end

        def total_minutes(recipe)
          [ recipe.prep_time, recipe.cook_time ].compact.sum if recipe.prep_time || recipe.cook_time
        end
    end
  end
end
