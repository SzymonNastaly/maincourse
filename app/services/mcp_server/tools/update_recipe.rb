module McpServer
  module Tools
    class UpdateRecipe < Tool
      ATTRIBUTES = {
        name: :name, instructions: :instructions, servings: :servings, prep_time_minutes: :prep_time,
        cook_time_minutes: :cook_time, notes: :notes, favorite: :favorite, source_url: :source_url
      }.freeze

      tool_name "update_recipe"
      title "Update recipe"
      description "Changes fields of an existing recipe. Only the fields given are changed; a given ingredients or " \
        "instructions list replaces the whole list. Can also move the recipe to another cookbook or replace its cover image."
      annotations read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: true
      input_schema(
        type: "object", additionalProperties: false, required: [ "recipe_id" ],
        properties: {
          recipe_id: { type: "integer", minimum: 1 },
          name: { type: "string", minLength: 1, maxLength: 200 },
          ingredients: { type: "array", minItems: 1, maxItems: 100, items: { type: "string", minLength: 1, maxLength: 300 },
                         description: "Replaces the whole ingredient list." },
          instructions: { type: "array", minItems: 1, maxItems: 100, items: { type: "string", minLength: 1, maxLength: 2000 },
                          description: "Replaces all steps." },
          servings: { type: "integer", minimum: 1, maximum: 100 },
          prep_time_minutes: { type: "integer", minimum: 0, maximum: 10080 },
          cook_time_minutes: { type: "integer", minimum: 0, maximum: 10080 },
          notes: { type: "string", maxLength: 5000 },
          favorite: { type: "boolean" },
          source_url: { type: "string", format: "uri", maxLength: 2000 },
          image_url: { type: "string", pattern: "^https://", maxLength: 2000,
                       description: "Public https URL of a photo that replaces the cover image." },
          cookbook: { type: "string", maxLength: 100, description: "Name of the cookbook to move the recipe to." }
        }
      )

      def call(recipe_id:, ingredients: nil, cookbook: nil, image_url: nil, **fields)
        recipe = caller.recipe!(recipe_id)
        if recipe.pending?
          raise Refusal.new(:recipe_still_importing, "This recipe is still importing. Change it once the import has finished.")
        end

        changes = fields.to_h { |field, value| [ ATTRIBUTES.fetch(field), value ] }
        changes[:ingredient_lines] = ingredients if ingredients
        target_cookbook = caller.cookbook!(cookbook) if cookbook
        raise Refusal.new(:nothing_to_change, "Give at least one field to change.") if changes.empty? && target_cookbook.nil? && image_url.nil?

        source_cookbook = recipe.cookbook
        recipe.with_lock do
          raise Refusal.new(:recipe_not_found, "Recipe not found.") unless recipe.cookbook_id == source_cookbook.id

          recipe.update!(changes) if changes.any?
          if target_cookbook && target_cookbook.id != recipe.cookbook_id
            Recipes::Move.call(
              recipe: recipe,
              destination_cookbook: target_cookbook,
              expected_cookbook: source_cookbook,
              user: caller.user
            )
          end
        end
        image = Recipes::CoverImage.attach_from_url(recipe, image_url, require_https: true) if image_url
        changed = [ *fields.keys, (:ingredients if ingredients), (:cookbook if cookbook), (:image if image&.attached?) ].compact

        ok "#{updated_text(recipe, changed)}#{image_note(image)}",
          recipe: recipe_summary(recipe), changed:, image: image_summary(image)
      end

      private
        def updated_text(recipe, changed)
          return "\"#{recipe.name}\" was not changed. #{recipe_url(recipe)}" if changed.empty?

          "Updated \"#{recipe.name}\": #{changed.join(", ")}. #{recipe_url(recipe)}"
        end
    end
  end
end
