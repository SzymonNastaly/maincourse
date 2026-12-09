require "test_helper"

class IngredientTest < ActiveSupport::TestCase
  test "needs_enrichment? requires current contract version and canonical metadata" do
    ingredient = Ingredient.new(
      raw: "2 EL Olivenöl",
      name: "Olivenöl",
      amount: 2,
      unit: "EL",
      canonical_name: "olive oil",
      category: "oils_spices_condiments"
    )

    assert ingredient.needs_enrichment?

    ingredient.enrichment_version = Llm::IngredientInstructions::VERSION
    assert_not ingredient.needs_enrichment?

    ingredient.canonical_name = nil
    assert ingredient.needs_enrichment?
  end

  test "quantity_text formats amounts, ranges, glyphs and units" do
    {
      { amount: 200, unit: "g" } => "200 g",
      { amount: 0.5, unit: "tsp" } => "½ tsp",
      { amount: 2, amount_max: 3 } => "2–3",
      { amount: 200, amount_max: 250, unit: "g" } => "200–250 g",
      { amount: 1.5 } => "1.5",
      { amount: 2.0 } => "2",
      { unit: "pinch" } => "pinch",
      { amount_max: 3 } => "",
      {} => ""
    }.each do |attributes, text|
      assert_equal text, Ingredient.new(**attributes).quantity_text(locale: :en), attributes.inspect
    end
  end

  test "quantity_text localizes the decimal separator" do
    assert_equal "1,2–2,4 tbsp", Ingredient.new(amount: 1.2, amount_max: 2.4, unit: "tbsp").quantity_text(locale: :pl)
  end

  test "quantity_text scales amounts" do
    assert_equal "300–375 g", Ingredient.new(amount: 200, amount_max: 250, unit: "g").quantity_text(locale: :en, scale: Rational(3, 2))
    assert_equal "⅓ cup", Ingredient.new(amount: 0.5, unit: "cup").quantity_text(locale: :en, scale: Rational(2, 3))
  end
end
