require "test_helper"

class IngredientTest < ActiveSupport::TestCase
  setup do
    @recipe = recipes(:one)
  end

  test "is invalid without raw" do
    ingredient = Ingredient.new(recipe: @recipe, name: "flour")
    assert_not ingredient.valid?
    assert_includes ingredient.errors[:raw], "can't be blank"
  end

  test "is valid without name (parser fills it in later)" do
    ingredient = Ingredient.new(recipe: @recipe, raw: "1 cup flour")
    assert ingredient.valid?
  end

  test "is invalid without recipe" do
    ingredient = Ingredient.new(raw: "salt", name: "salt")
    assert_not ingredient.valid?
  end

  test "parsed? is true when amount present" do
    ingredient = Ingredient.new(raw: "1 cup flour", name: "flour", amount: 1)
    assert ingredient.parsed?
  end

  test "parsed? is true when unit present" do
    ingredient = Ingredient.new(raw: "a pinch of salt", name: "salt", unit: "pinch")
    assert ingredient.parsed?
  end

  test "parsed? is false when neither amount nor unit set" do
    ingredient = Ingredient.new(raw: "salt", name: "salt")
    assert_not ingredient.parsed?
  end

  test "needs enrichment until processed with the current contract version" do
    ingredient = Ingredient.new(
      raw: "Salz nach Geschmack",
      name: "Salz",
      canonical_name: "salt",
      category: "oils_spices_condiments"
    )

    assert ingredient.needs_enrichment?

    ingredient.enrichment_version = Llm::IngredientInstructions::VERSION

    assert_not ingredient.needs_enrichment?
  end

  test "quantity fields do not imply enrichment completion" do
    ingredient = Ingredient.new(raw: "2 EL Olivenöl", name: "Olivenöl", amount: 2, unit: "EL")

    assert ingredient.parsed?
    assert ingredient.needs_enrichment?
  end

  test "current version without required canonical metadata still needs enrichment" do
    ingredient = Ingredient.new(
      raw: "salt",
      category: "oils_spices_condiments",
      enrichment_version: Llm::IngredientInstructions::VERSION
    )

    assert ingredient.needs_enrichment?
  end

  test "validates normalized category and unit vocabularies" do
    ingredient = Ingredient.new(
      recipe: @recipe,
      raw: "2 splashes oil",
      canonical_name: "oil",
      canonical_unit: "splash",
      category: "somewhere"
    )

    assert_not ingredient.valid?
    assert_includes ingredient.errors[:canonical_unit], "is not included in the list"
    assert_includes ingredient.errors[:category], "is not included in the list"
  end

  test "validates canonical names contain lowercase ASCII letters digits and spaces only" do
    ingredient = Ingredient.new(recipe: @recipe, raw: "Olivenöl", canonical_name: "olive_oil")

    assert_not ingredient.valid?
    assert_includes ingredient.errors[:canonical_name], "is invalid"

    ingredient.canonical_name = "2 percent milk"

    assert ingredient.valid?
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
