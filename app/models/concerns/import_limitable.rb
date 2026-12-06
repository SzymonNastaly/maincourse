module ImportLimitable
  extend ActiveSupport::Concern

  FREE_MONTHLY_IMPORT_LIMIT = 15

  class LimitReached < StandardError
    attr_reader :limit, :resets_on

    def initialize(limit:, resets_on:)
      @limit = limit
      @resets_on = resets_on
      super("Monthly import limit of #{limit} reached")
    end
  end

  # Runs the block under the user's row lock so concurrent imports cannot race
  # past the limit. A truthy `existing` result is returned instead, using no
  # slot, so a retried request still succeeds at the limit.
  def within_import_limit(existing: nil, source_type: "url")
    with_lock do
      found = existing&.call
      if found
        found
      elsif import_limit_reached?
        raise LimitReached.new(limit: FREE_MONTHLY_IMPORT_LIMIT, resets_on: Date.current.next_month.beginning_of_month)
      else
        result = yield
        recipe_import_events.create!(
          recipe: result.is_a?(Recipe) ? result : nil,
          source_type: source_type
        )
        result
      end
    end
  end

  def monthly_import_count
    recipe_import_events
      .where(created_at: Time.current.beginning_of_month..)
      .count
  end

  def import_limit_reached?
    return false if pro?

    monthly_import_count >= FREE_MONTHLY_IMPORT_LIMIT
  end

  def remaining_imports
    return Float::INFINITY if pro?

    [ FREE_MONTHLY_IMPORT_LIMIT - monthly_import_count, 0 ].max
  end
end
