class ParseInstructionTimersJob < ApplicationJob
  MAX_STEPS = InstructionTimerParser::MAX_STEPS
  MAX_LOG_ERROR_LENGTH = 200

  queue_as :default
  # An import saves the recipe several times; run one parse at a time per
  # recipe so the duplicates find it already parsed instead of paying again.
  limits_concurrency to: 1, key: ->(recipe_id) { recipe_id }

  def perform(recipe_id)
    recipe = Recipe.find_by(id: recipe_id)
    return unless recipe&.needs_timers?

    steps = Array(recipe.instructions)
    if steps.size > MAX_STEPS
      Rails.logger.warn "[ParseInstructionTimersJob] truncating #{steps.size} steps to #{MAX_STEPS} for recipe #{recipe.id}"
    end

    bounded_timers = InstructionTimerParser.call(steps.first(MAX_STEPS))
    return unless bounded_timers

    timers = bounded_timers + Array.new([ steps.size - bounded_timers.size, 0 ].max) { [] }

    recipe.with_lock do
      # The steps were edited while the LLM ran; that edit queued its own parse.
      next unless recipe.instructions == steps && recipe.needs_timers?

      recipe.update!(instruction_timers: timers, timers_version: Llm::TimerInstructions::VERSION)
    end
  rescue ActiveRecord::RecordInvalid => error
    Rails.logger.warn "[ParseInstructionTimersJob] invalid update for recipe #{recipe_id}: #{error.class}: #{error.message.to_s.squish.truncate(MAX_LOG_ERROR_LENGTH)}"
    raise
  end
end
