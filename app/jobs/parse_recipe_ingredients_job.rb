class ParseRecipeIngredientsJob < ApplicationJob
  MAX_INGREDIENTS = IngredientParser::MAX_ITEMS
  MAX_LOG_ERROR_LENGTH = 200

  queue_as :default
  limits_concurrency to: 1, key: ->(recipe_id) { recipe_id }

  def perform(recipe_id)
    recipe = Recipe.find_by(id: recipe_id)
    return unless recipe

    pending_rows = recipe.ingredients.select(&:needs_enrichment?)
    return if pending_rows.empty?

    if pending_rows.size > MAX_INGREDIENTS
      Rails.logger.warn "[ParseRecipeIngredientsJob] truncating #{pending_rows.size} ingredients to #{MAX_INGREDIENTS} for recipe #{recipe.id}"
    end

    rows = pending_rows.first(MAX_INGREDIENTS)
    parsed = IngredientParser.call(rows.map(&:raw))
    parsed_by_raw = parsed.index_by { |h| h[:raw] }

    Ingredient.transaction do
      rows.each do |ingredient|
        hit = parsed_by_raw[ingredient.raw.to_s.strip]
        next unless hit

        current = Ingredient.find_by(id: ingredient.id)
        next unless current && current.raw == ingredient.raw && current.needs_enrichment?

        current.update!(
          name: hit[:name].presence || current.raw,
          amount: hit[:amount],
          amount_max: hit[:amount_max],
          unit: hit[:unit],
          note: hit[:note],
          canonical_name: hit[:canonical_name],
          canonical_unit: hit[:canonical_unit],
          category: hit[:category],
          enrichment_version: hit[:enrichment_version]
        )
      end
    end
  rescue ActiveRecord::RecordInvalid => error
    Rails.logger.warn "[ParseRecipeIngredientsJob] invalid update for recipe #{recipe_id}: #{error.class}: #{error.message.to_s.squish.truncate(MAX_LOG_ERROR_LENGTH)}"
    raise
  end
end
