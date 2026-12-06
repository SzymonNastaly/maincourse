module Recipes
  # Starts a background import of a recipe page or video link.
  module Import
    class InvalidUrl < StandardError; end

    # Returns the pending placeholder. A still-pending import of the same URL by
    # the same user in the same cookbook is returned instead of starting another.
    def self.start(user:, cookbook:, url:)
      url = url.to_s.strip
      validation = RecipeImporters::UrlValidator.new(url).validate
      raise InvalidUrl, validation.error unless validation.success?

      recipe = user.within_import_limit(existing: -> { cookbook.recipes.pending.find_by(user:, source_url: url) }) do
        cookbook.recipes.create!(name: Recipe::IMPORT_PLACEHOLDER_NAME, source_url: url, import_status: :pending, user:)
      end
      RecipeImportJob.perform_later(user.id, recipe.id, url) if recipe.previously_new_record?
      recipe
    end
  end
end
