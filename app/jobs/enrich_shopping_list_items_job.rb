# Confirms shopping list item categories with the ingredient parser. Items are
# usable (and usually already provisionally categorized) before this runs.
class EnrichShoppingListItemsJob < ApplicationJob
  class IncompleteEnrichment < StandardError; end

  MAX_ITEMS_PER_CALL = 100
  MAX_LOG_ERROR_LENGTH = 200
  MAX_INCOMPLETE_IDS_IN_ERROR = 10

  queue_as :default

  # The parser turns LLM outages into fallbacks, so spread the retries over
  # about half an hour. Items that still fail are asked for again on their next
  # edit, or by `bin/rails shopping_list:enqueue_enrichment`.
  retry_on IncompleteEnrichment, wait: ->(executions) { executions * 5.minutes }, attempts: 4 do |_job, error|
    Rails.logger.warn "[EnrichShoppingListItemsJob] giving up: #{error.message.to_s.squish.truncate(MAX_LOG_ERROR_LENGTH)}"
  end

  def perform(ids)
    unique_ids = Array(ids).uniq
    return if unique_ids.empty?

    incomplete = []

    unique_ids.each_slice(MAX_ITEMS_PER_CALL) do |chunk_ids|
      incomplete.concat(enrich_chunk(chunk_ids))
    end

    raise IncompleteEnrichment, incomplete_error_message(incomplete) if incomplete.any?
  end

  private

  def enrich_chunk(chunk_ids)
    snapshots = ShoppingListItem.where(id: chunk_ids).select(&:needs_enrichment?)
      .map { |item| [ item.id, item.name, item.enrichment_input ] }
    return [] if snapshots.empty?

    # The LLM call happens outside any transaction or lock.
    parsed = IngredientParser.call(snapshots.map(&:last)).index_by { |hit| hit[:raw] }
    incomplete = []

    snapshots.each do |id, name, input|
      hit = parsed[input]
      unless hit&.dig(:enrichment_version) && hit[:category].present?
        incomplete << id
        next
      end

      item = ShoppingListItem.find_by(id: id)
      next if item.nil?

      item.with_lock do
        # Skip rows renamed or completed while the parser was running.
        next unless item.name == name && item.needs_enrichment?

        # Metadata only: keep updated_at (stale-list nudges read it) and skip
        # the Turbo refresh, since nothing the web list renders changed.
        item.update_columns(
          category: confirmed_category(hit[:category], item.category),
          canonical_name: hit[:canonical_name],
          enrichment_version: hit[:enrichment_version]
        )
      end
    end

    incomplete
  end

  def incomplete_error_message(incomplete)
    sample = incomplete.first(MAX_INCOMPLETE_IDS_IN_ERROR).join(", ")
    suffix = incomplete.size > MAX_INCOMPLETE_IDS_IN_ERROR ? ", ... (#{incomplete.size} total)" : ""
    "parser fallback for #{incomplete.size} item(s): #{sample}#{suffix}".truncate(MAX_LOG_ERROR_LENGTH)
  end

  # The parser reports a missing category as "other"; a specific provisional
  # guess is more useful than that.
  def confirmed_category(parsed, provisional)
    parsed == "other" && provisional.present? ? provisional : parsed
  end
end
