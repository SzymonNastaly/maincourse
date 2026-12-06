module ShoppingList
  # What a recipe's ingredients look like as shopping list items.
  module RecipeItems
    # details uses a POSIX decimal point whatever the UI locale: it is stored as
    # shared text on the list (docs/shopping-list.md).
    Entry = Data.define(:ingredient, :name, :details, :staple)

    # servings: nil keeps the recipe's amounts; otherwise they scale by
    # servings / recipe.servings.
    def self.for(recipe, servings: nil)
      scale = servings && recipe.servings.to_i.positive? ? Rational(servings, recipe.servings) : 1

      recipe.ingredients.map do |ingredient|
        Entry.new(
          ingredient:,
          name: ingredient.name.presence || ingredient.raw,
          details: [ ingredient.quantity_text(locale: :en, scale:).presence, ingredient.note.presence ].compact.join(", "),
          staple: !Policy.default_included?(ingredient.canonical_name)
        )
      end
    end
  end
end
