class Ingredient < ApplicationRecord
  belongs_to :recipe, inverse_of: :ingredients

  validates :raw, presence: true
  validates :canonical_name, format: { with: Llm::IngredientInstructions::CANONICAL_NAME_FORMAT }, allow_nil: true
  validates :canonical_unit, inclusion: { in: Llm::IngredientInstructions::UNITS }, allow_nil: true
  validates :category, inclusion: { in: Llm::IngredientInstructions::CATEGORIES }, allow_nil: true

  UNICODE_FRACTIONS = {
    BigDecimal("0.25")    => "\u00BC",
    BigDecimal("0.5")     => "\u00BD",
    BigDecimal("0.75")    => "\u00BE",
    BigDecimal("0.3333")  => "\u2153",
    BigDecimal("0.6667")  => "\u2154",
    BigDecimal("0.125")   => "\u215B",
    BigDecimal("0.375")   => "\u215C",
    BigDecimal("0.625")   => "\u215D",
    BigDecimal("0.875")   => "\u215E"
  }.freeze

  # "200 g", "½ tsp", "2–3", "200–250 g", "pinch", or "". The portion scaler's
  # JavaScript mirrors this so server and client render alike.
  def quantity_text(locale: I18n.locale, scale: 1)
    quantity = [ amount, amount_max ].compact.map { |value| format_amount(value * scale, locale) }.join("\u2013") if amount
    [ quantity, unit.presence ].compact.join(" ")
  end

  def parsed?
    amount.present? || unit.present?
  end

  # With no separate quantity or note, shortening "a handful of basil" to
  # "basil" would lose the only measure we have.
  def display_name
    return raw unless parsed? || note.present?

    name.presence || raw
  end

  def needs_enrichment?
    enrichment_version != Llm::IngredientInstructions::VERSION || canonical_name.blank? || category.blank?
  end

  private

  def format_amount(value, locale)
    decimal = BigDecimal(value, 10)
    fraction = UNICODE_FRACTIONS.find { |key, _glyph| (decimal - key).abs < BigDecimal("0.005") }&.last
    fraction || ActiveSupport::NumberHelper.number_to_rounded(decimal, precision: 2, strip_insignificant_zeros: true, delimiter: "", locale:)
  end
end
