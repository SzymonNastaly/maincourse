module ShoppingList
  # Guesses a shopping item's category from confirmed recipe ingredients and
  # shopping list items that share its name, so most items land in an aisle
  # without waiting for the LLM. Counting confirmed shopping items means a
  # non-recipe item (dish soap, coffee) needs the LLM only the first time.
  # SQLite's lower() only folds ASCII; both sides fold the same way, so
  # non-ASCII names still match when typed with the same case.
  class CategoryLookup
    Match = Data.define(:category, :canonical_name)

    def self.call(name, cookbook_id:)
      name = name.to_s.strip
      return nil if name.blank? || cookbook_id.blank?

      counts = confirmed_ingredient_counts(name, cookbook_id)
        .merge(confirmed_shopping_item_counts(name, cookbook_id)) { |_key, a, b| a + b }
      # Ties break alphabetically so the result doesn't depend on row order.
      category, canonical_name = counts.min_by { |(category, canonical_name), count| [ -count, category, canonical_name ] }&.first

      category && Match.new(category:, canonical_name:)
    end

    def self.confirmed_ingredient_counts(name, cookbook_id)
      Ingredient
        .joins(:recipe)
        .where(recipes: { cookbook_id: cookbook_id })
        .where("lower(ingredients.name) = lower(?)", name)
        .where(enrichment_version: Llm::IngredientInstructions::VERSION)
        .where.not(category: nil)
        .where.not(canonical_name: nil)
        .group(:category, :canonical_name)
        .count
    end
    private_class_method :confirmed_ingredient_counts

    def self.confirmed_shopping_item_counts(name, cookbook_id)
      ShoppingListItem
        .where(cookbook_id: cookbook_id)
        .where("lower(name) = lower(?)", name)
        .where(enrichment_version: Llm::IngredientInstructions::VERSION)
        .where.not(category: nil)
        .where.not(canonical_name: nil)
        .group(:category, :canonical_name)
        .count
    end
    private_class_method :confirmed_shopping_item_counts
  end
end
