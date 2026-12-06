class RecipeContentImportJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  MAX_COVER_IMAGE_CANDIDATES = 3
  COVER_IMAGE_TOTAL_BUDGET = 20.0

  def perform(user_id, recipe_id, source_url, json_ld_strings, html, meta_tags = {}, cover_image_candidates = [])
    user = User.find_by(id: user_id)
    return unless user

    recipe = user.recipes.find_by(id: recipe_id)
    return unless recipe
    return if recipe.completed?

    result = extract_from_content(source_url, json_ld_strings, html, meta_tags)
    domain = extract_domain(source_url)

    if result.success?
      recipe.apply_extracted_attributes!(result.recipe_attributes.merge(import_status: :completed))
      ParseRecipeIngredientsJob.perform_later(recipe.id) if recipe.ingredients.any?(&:needs_enrichment?)
      attach_best_cover_image(recipe, result.cover_image_url, meta_tags, cover_image_candidates)
      Sentry.logger.info("recipe.import.success", domain: domain, channel: "share_extension", recipe_id: recipe_id)
    else
      error_message = build_error_message(source_url)
      recipe.update!(
        import_status: :failed,
        error_message: error_message, import_error_code: "import_failed"
      )
      Sentry.logger.warn("recipe.import.failure", domain: domain, channel: "share_extension", recipe_id: recipe_id, error_code: result.error_code.to_s, error: result.error)
      Rails.logger.error "[RecipeContentImportJob] Import failed for recipe #{recipe_id} (#{sanitize_url(source_url)}): #{result.error}"
    end
  rescue => error
    if recipe
      error_message = build_error_message(source_url)
      recipe.update(
        import_status: :failed,
        error_message: error_message, import_error_code: "import_failed"
      )
    end
    Rails.logger.error "[RecipeContentImportJob] Unexpected error for recipe #{recipe_id}: #{error.class} - #{error.message}"
    raise
  end

  private

  def extract_from_content(source_url, json_ld_strings, html, meta_tags)
    if RecipeImporters::TiktokVideoExtractor.supports_url?(source_url)
      return RecipeImporters::TiktokVideoExtractor.new(source_url).extract
    end

    if RecipeImporters::InstagramReelExtractor.supports_url?(source_url)
      return RecipeImporters::InstagramReelExtractor.new(source_url, page_description: meta_tags["og:description"]).extract
    end

    json_ld_error = nil
    llm_error = nil
    safe_log_url = sanitize_url(source_url)

    # Try JSON-LD first: parse provided blocks directly (no HTML reconstruction)
    if json_ld_strings.present?
      result = RecipeImporters::JsonLdExtractor.new("", source_url).extract_from_json_ld_strings(json_ld_strings)
      return result if result.success?
      json_ld_error = "#{result.error_code}: #{result.error}"
      Rails.logger.info "[RecipeContentImportJob] JSON-LD extraction failed for #{safe_log_url}: #{json_ld_error}"
    else
      json_ld_error = "no json_ld_strings provided"
    end

    # Fall back to LLM extraction with the cleaned HTML
    if html.present?
      result = RecipeImporters::LlmExtractor.new(html, source_url).extract
      return result if result.success?
      llm_error = "#{result.error_code}: #{result.error}"
      Rails.logger.info "[RecipeContentImportJob] LLM extraction failed for #{safe_log_url}: #{llm_error}"
    else
      llm_error = "no html provided"
    end

    RecipeImporter::Result.new(
      success?: false,
      recipe_attributes: {},
      cover_image_url: nil,
      error: "All extraction methods failed — json_ld: [#{json_ld_error}], llm: [#{llm_error}]",
      error_code: :no_recipe_found
    )
  end

  def attach_best_cover_image(recipe, extracted_cover_image_url, meta_tags, cover_image_candidates)
    urls = [
      extracted_cover_image_url,
      meta_tags["og:image:secure_url"],
      meta_tags["og:image"],
      meta_tags["twitter:image"],
      *Array(cover_image_candidates)
    ].map { |url| url.to_s.strip }.compact_blank.uniq.first(MAX_COVER_IMAGE_CANDIDATES)

    if urls.empty?
      Rails.logger.info("[RecipeContentImportJob] No cover image candidate found (json-ld/meta/dom candidates missing)")
      return
    end

    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    urls.each do |url|
      remaining_budget = COVER_IMAGE_TOTAL_BUDGET - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at)
      break if remaining_budget <= 0

      return if Recipes::CoverImage.attach_from_url(recipe, url, total_timeout: [ 15.0, remaining_budget ].min).attached?
    end

    Rails.logger.info("[RecipeContentImportJob] Could not attach cover image for recipe #{recipe.id} after #{urls.size} attempts")
  end

  def sanitize_url(url)
    RecipeImporters::UrlValidator.sanitize_for_log(url)
  end

  def build_error_message(url)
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
