module McpServer
  module Tools
    class SaveRecipe < Tool
      # An identical save inside this window is a retry and returns the first recipe.
      REPLAY_WINDOW = 10.minutes

      tool_name "save_recipe"
      title "Save recipe"
      description "Saves a new recipe to one of the user's MainCourse cookbooks from a name, ingredient list and steps. " \
        "Counts toward the monthly import allowance on the free plan. Returns a link to the saved recipe."
      annotations read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: true
      input_schema(
        type: "object", additionalProperties: false, required: %w[name ingredients instructions],
        properties: {
          name: { type: "string", minLength: 1, maxLength: 200, description: "Recipe title." },
          ingredients: { type: "array", minItems: 1, maxItems: 100, items: { type: "string", minLength: 1, maxLength: 300 },
                         description: "One ingredient per entry with its quantity, for example \"200 g arborio rice\"." },
          instructions: { type: "array", minItems: 1, maxItems: 100, items: { type: "string", minLength: 1, maxLength: 2000 },
                          description: "Steps in order, one per entry, without step numbers." },
          servings: { type: "integer", minimum: 1, maximum: 100 },
          prep_time_minutes: { type: "integer", minimum: 0, maximum: 10080 },
          cook_time_minutes: { type: "integer", minimum: 0, maximum: 10080 },
          notes: { type: "string", maxLength: 5000 },
          source_url: { type: "string", format: "uri", maxLength: 2000, description: "Web page the recipe came from." },
          image_url: { type: "string", pattern: "^https://", maxLength: 2000,
                       description: "Public https URL of a photo (JPEG, PNG or WebP, up to 15 MB) used as the cover image." },
          cookbook: { type: "string", maxLength: 100,
                      description: "Name of the cookbook to save into. Defaults to the personal cookbook." }
        }
      )

      def call(name:, ingredients:, instructions:, cookbook: nil, image_url: nil, servings: nil,
               prep_time_minutes: nil, cook_time_minutes: nil, notes: nil, source_url: nil)
        user = caller.user
        book = caller.cookbook!(cookbook)
        attributes = { name:, instructions:, servings:, prep_time: prep_time_minutes, cook_time: cook_time_minutes, notes:, source_url: }

        recipe = user.within_import_limit(existing: -> { twin(book, attributes, ingredients) }) do
          book.recipes.create!(attributes.merge(user:, import_status: :completed, ingredient_lines: ingredients))
        end
        created = recipe.previously_new_record?
        # Outside the lock, and on a replay too, so a crash between the save and the download heals on retry.
        image = Recipes::CoverImage.attach_from_url(recipe, image_url, require_https: true) if image_url && !recipe.cover_image.attached?

        ok "#{saved_text(recipe, created)}#{image_note(image)}",
          recipe: recipe_summary(recipe), created:, image: image_summary(image),
          imports_remaining: (user.remaining_imports unless user.pro?)
      end

      private
        def twin(cookbook, attributes, ingredients)
          lines = ingredients.map(&:strip).compact_blank
          cookbook.recipes.completed.includes(:ingredients)
            .where(user: caller.user, name: attributes[:name], created_at: REPLAY_WINDOW.ago..)
            .find { |recipe| recipe.instructions == attributes[:instructions] && recipe.ingredients.map(&:raw) == lines }
        end

        def saved_text(recipe, created)
          if created
            "Saved \"#{recipe.name}\" to #{recipe.cookbook.display_name}. View it or add your own photo: #{recipe_url(recipe)}"
          else
            "This recipe is already saved as \"#{recipe.name}\" in #{recipe.cookbook.display_name}: #{recipe_url(recipe)}"
          end
        end
    end
  end
end
