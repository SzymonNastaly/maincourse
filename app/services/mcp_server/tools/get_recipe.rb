module McpServer
  module Tools
    class GetRecipe < Tool
      tool_name "get_recipe"
      title "Get recipe"
      description "Returns one recipe in full: ingredients, steps, times, notes, source and its link in MainCourse."
      annotations read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false
      input_schema(
        type: "object", additionalProperties: false, required: [ "recipe_id" ],
        properties: {
          recipe_id: { type: "integer", minimum: 1,
                       description: "The id from save_recipe, import_recipe_from_url or search_recipes." }
        }
      )

      def call(recipe_id:)
        recipe = caller.recipe!(recipe_id)
        ok text(recipe), recipe: recipe_summary(recipe).merge(
          import_status: recipe.import_status, error_message: (recipe.error_message if recipe.failed?),
          servings: recipe.servings, prep_time_minutes: recipe.prep_time, cook_time_minutes: recipe.cook_time,
          ingredients: recipe.ingredients.map(&:raw), instructions: recipe.instructions,
          notes: recipe.notes, source_url: recipe.source_url, favorite: recipe.favorite, has_photo: recipe.cover_image.attached?
        )
      end

      private
        def text(recipe)
          if recipe.pending?
            "Still importing from #{recipe.source_url}; check again shortly. #{recipe_url(recipe)}"
          elsif recipe.failed?
            "The import from #{recipe.source_url} failed: #{recipe.error_message} #{recipe_url(recipe)}"
          else
            [ "#{heading(recipe)}\n#{recipe_url(recipe)}", ingredients(recipe), steps(recipe), notes(recipe) ].compact.join("\n\n")
          end
        end

        def heading(recipe)
          details = [ "#{recipe.name} (#{recipe.cookbook.display_name})" ]
          details << "serves #{recipe.servings}" if recipe.servings
          details << "prep #{duration_text(recipe.prep_time)}" if recipe.prep_time.to_i.positive?
          details << "cook #{duration_text(recipe.cook_time)}" if recipe.cook_time.to_i.positive?
          details.join(", ")
        end

        def ingredients(recipe)
          return if recipe.ingredients.empty?

          [ "Ingredients", *recipe.ingredients.map { |ingredient| "- #{ingredient.raw}" } ].join("\n")
        end

        def steps(recipe)
          return if recipe.instructions.empty?

          [ "Steps", *recipe.instructions.each_with_index.map { |step, index| "#{index + 1}. #{step}" } ].join("\n")
        end

        def notes(recipe)
          [ ("Notes\n#{recipe.notes}" if recipe.notes.present?), ("Source: #{recipe.source_url}" if recipe.source_url.present?) ]
            .compact.join("\n\n").presence
        end
    end
  end
end
