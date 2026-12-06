require "marcel"
require "stringio"

class RecipeImportJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  MAX_COVER_IMAGE_SIZE = 15.megabytes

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
      attach_cover_image(recipe, result.cover_image_url) if result.cover_image_url.present?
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

  def attach_cover_image(recipe, image_url)
    response = cover_image_client.get(image_url)

    unless response.success?
      Rails.logger.info "[RecipeImportJob] Cover image fetch failed (HTTP #{response.status}) for recipe #{recipe.id}"
      return
    end

    if response.body.blank? || response.body.bytesize.zero?
      Rails.logger.info "[RecipeImportJob] Cover image empty body for recipe #{recipe.id}"
      return
    end

    sniffed_content_type = Marcel::MimeType.for(StringIO.new(response.body))
    unless Recipe::ALLOWED_IMAGE_TYPES.include?(sniffed_content_type)
      Rails.logger.info "[RecipeImportJob] Cover image disallowed sniffed type for recipe #{recipe.id}: #{sniffed_content_type}"
      return
    end

    filename = extract_filename(image_url)
    attached = recipe.cover_image.attach(
      io: StringIO.new(response.body),
      filename: filename,
      content_type: sniffed_content_type
    )
    unless attached
      Rails.logger.info "[RecipeImportJob] Cover image attach failed validation for recipe #{recipe.id}: #{recipe.errors.full_messages.to_sentence}"
    end
  rescue RecipeImporters::SafeHttpClient::Error => error
    Rails.logger.info "[RecipeImportJob] Skipping cover image for recipe #{recipe.id}: #{error.class} - #{error.message}"
  rescue => error
    Rails.logger.error "[RecipeImportJob] Cover image attach failed for recipe #{recipe.id}: #{error.class} - #{error.message}"
  end

  def cover_image_client
    RecipeImporters::SafeHttpClient.new(
      max_bytes: MAX_COVER_IMAGE_SIZE,
      allowed_content_types: Recipe::ALLOWED_IMAGE_TYPES,
      max_redirects: 5,
      open_timeout: 5,
      read_timeout: 10,
      total_timeout: 15,
      headers: { "User-Agent" => "Mozilla/5.0 (compatible; Hauptgang Recipe Importer)" }
    )
  end

  def sanitize_url(url)
    RecipeImporters::UrlValidator.sanitize_for_log(url)
  end

  def extract_filename(url)
    uri = URI.parse(url)
    name = File.basename(uri.path.to_s)
    name.presence || "cover-image"
  rescue URI::InvalidURIError
    "cover-image"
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
