class RecipeImportJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  def perform(user_id, recipe_id, source_url)
    user = User.find_by(id: user_id)
    return unless user

    recipe = user.recipes.find_by(id: recipe_id)
    return unless recipe
    return if recipe.completed?

    result = RecipeImporter.new(source_url).import

    domain = extract_domain(source_url)

    if result.success?
      recipe.apply_extracted_attributes!(result.recipe_attributes.merge(import_status: :completed))
      enqueue_ingredient_parse(recipe)
      Recipes::CoverImage.attach_from_url(recipe, result.cover_image_url) if result.cover_image_url.present?
      Sentry.logger.info("recipe.import.success", domain: domain, channel: "url", recipe_id: recipe_id)
    else
      error_message = build_error_message(source_url, result.error_code)
      recipe.update!(
        import_status: :failed,
        error_message: error_message, import_error_code: "import_failed"
      )
      Sentry.logger.warn("recipe.import.failure", domain: domain, channel: "url", recipe_id: recipe_id, error_code: result.error_code.to_s, error: result.error)
      Rails.logger.error "[RecipeImportJob] Import failed for recipe #{recipe_id} (#{sanitize_url(source_url)}): #{result.error}"
    end
  rescue => error
    if recipe
      error_message = build_error_message(source_url, :unexpected_error)
      recipe.update(
        import_status: :failed,
        error_message: error_message, import_error_code: "import_failed"
      )
    end
    Rails.logger.error "[RecipeImportJob] Unexpected error for recipe #{recipe_id}: #{error.class} - #{error.message}"
    raise
  end

  private

  def enqueue_ingredient_parse(recipe)
    return unless recipe.ingredients.any?(&:needs_enrichment?)
    ParseRecipeIngredientsJob.perform_later(recipe.id)
  end

  def sanitize_url(url)
    RecipeImporters::UrlValidator.sanitize_for_log(url)
  end

  def build_error_message(url, _error_code = nil)
    domain = extract_domain(url)
    "Import from #{domain} failed."
  end

  def extract_domain(url)
    return "unknown source" if url.blank?

    uri = URI.parse(url)
    host = uri.host || "unknown source"
    host.delete_prefix("www.")
  rescue URI::InvalidURIError
    "unknown source"
  end
end
