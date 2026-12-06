module McpServer
  module Tools
    class ImportRecipeFromUrl < Tool
      tool_name "import_recipe_from_url"
      title "Import recipe from a link"
      description "Imports a recipe from a web page or a YouTube, TikTok or Instagram video link into a cookbook. " \
        "The import runs in the background and usually finishes within a minute; get_recipe reports its status. " \
        "Counts toward the monthly import allowance on the free plan."
      annotations read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: true
      input_schema(
        type: "object", additionalProperties: false, required: [ "url" ],
        properties: {
          url: { type: "string", format: "uri", maxLength: 2000, description: "Link to the recipe page or video." },
          cookbook: { type: "string", maxLength: 100,
                      description: "Name of the cookbook to import into. Defaults to the personal cookbook." }
        }
      )

      def call(url:, cookbook: nil)
        user = caller.user
        recipe = Recipes::Import.start(user:, cookbook: caller.cookbook!(cookbook), url:)

        ok text(recipe), recipe: recipe_summary(recipe), import_status: recipe.import_status,
          imports_remaining: (user.remaining_imports unless user.pro?)
      rescue Recipes::Import::InvalidUrl => error
        raise Refusal.new(:invalid_url, "That link cannot be imported: #{error.message}.")
      end

      private
        def text(recipe)
          started = recipe.previously_new_record? ? "Import started" : "This link is already being imported"
          "#{started} into #{recipe.cookbook.display_name}. It usually takes under a minute; " \
            "recipe id #{recipe.id} will show the result: #{recipe_url(recipe)}"
        end
    end
  end
end
