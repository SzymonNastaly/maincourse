require "schematist"

# Parses an array of free-form ingredient strings into structured hashes.
# Single batched LLM call; aligns output to inputs by the echoed `raw` field.
class IngredientParser
  MAX_ITEMS = 100
  MAX_LINE_LENGTH = 300
  MAX_TOTAL_CHARS = 15_000
  MAX_LOG_ERROR_LENGTH = 200

  class IngredientListSchema < Schematist::Schema
    array :ingredients, of: Llm::IngredientSchema, description: "Parsed ingredient list. Echo each input line verbatim into 'raw'."
  end

  def self.call(strings, language: nil)
    new(strings, language: language).call
  end

  def initialize(strings, language: nil)
    @strings = Array(strings).map { |s| s.to_s.strip }.reject(&:blank?)
    @language = language
  end

  def call
    return [] if @strings.empty?

    bounded = bounded_entries
    return fallback if bounded.empty?

    response = call_llm(bounded.map { |entry| entry[:prompt_line] })
    ingredients = response.parsed.is_a?(Hash) ? response.parsed["ingredients"] : nil
    align(ingredients, bounded)
  rescue RubyLLM::ConnectionError, Faraday::TimeoutError, Faraday::ConnectionFailed => e
    Rails.logger.warn "[IngredientParser] timeout: #{safe_error_message(e)} — falling back"
    fallback
  rescue RubyLLM::Error => e
    Rails.logger.warn "[IngredientParser] LLM error: #{safe_error_message(e)} — falling back"
    fallback
  rescue StandardError => e
    Rails.logger.warn "[IngredientParser] unexpected: #{e.class}: #{safe_error_message(e)} — falling back"
    fallback
  end

  private

  def bounded_entries
    entries = []
    total_chars = 0

    @strings.first(MAX_ITEMS).each do |raw|
      prompt_line = sanitize_line(raw)
      addition = entries.empty? ? prompt_line.length : prompt_line.length + 1
      break if total_chars + addition > MAX_TOTAL_CHARS

      entries << { raw: raw, prompt_line: prompt_line }
      total_chars += addition
    end

    entries
  end

  def sanitize_line(raw)
    raw.gsub(/\s*\R\s*/, " ")[0, MAX_LINE_LENGTH].strip
  end

  def call_llm(lines)
    Llm::Chat.build.with_schema(IngredientListSchema).ask(prompt(lines))
  end

  def prompt(lines)
    language = @language.to_s.strip.gsub(/\s*\R\s*/, " ")[0, 50].presence
    lang_hint = language ? "\nThe ingredients are in #{language}. Keep the names in that language." : ""
    <<~PROMPT
      Parse the following ingredient lines into structured fields.

      #{Llm::IngredientInstructions.prompt}

      Return one entry per input line, in the same order.#{lang_hint}

      Lines:
      ---
      #{lines.join("\n")}
      ---
    PROMPT
  end

  def align(parsed, bounded)
    parsed_by_raw = {}
    Array(parsed).each do |entry|
      next unless entry.is_a?(Hash)
      raw = entry["raw"].to_s.strip
      next if raw.blank?
      parsed_by_raw[raw] ||= entry
    end

    aligned = bounded.map do |entry|
      hit = parsed_by_raw[entry[:prompt_line]]
      hit ? coerce(hit, entry[:raw]) : fallback_entry(entry[:raw])
    end

    overflow = @strings.drop(bounded.length).map { |raw| fallback_entry(raw) }
    aligned + overflow
  end

  def coerce(entry, raw)
    name = entry["name"].to_s.strip.presence || raw
    canonical_name = Llm::IngredientInstructions.normalize_name(entry["canonical_name"])
    {
      name: name,
      amount: entry["amount"],
      amount_max: entry["amount_max"],
      unit: entry["unit"].to_s.strip.presence,
      note: entry["note"].to_s.strip.presence,
      canonical_name: canonical_name,
      canonical_unit: Llm::IngredientInstructions.normalize_unit(entry["canonical_unit"]),
      category: Llm::IngredientInstructions.normalize_category(entry["category"]),
      enrichment_version: canonical_name.present? ? Llm::IngredientInstructions::VERSION : nil,
      raw: raw
    }
  end

  def fallback
    @strings.map { |raw| fallback_entry(raw) }
  end

  def fallback_entry(raw)
    { name: raw, raw: raw }
  end

  def safe_error_message(error)
    error.message.to_s.squish.truncate(MAX_LOG_ERROR_LENGTH)
  end
end
