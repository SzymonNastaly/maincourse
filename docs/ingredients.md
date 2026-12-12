# Recipe Ingredients

Each ingredient is one ordered row. Keep the original line so a cook can still use the recipe if parsing fails.

## Data model

`Ingredient` rows belong to a `Recipe` via `has_many :ingredients, -> { order(:position) }, dependent: :destroy`. Columns:

- `recipe_id` — owner
- `position` — 0-based ordinal within the recipe; the default scope orders by it
- `raw` — the original free-form line as the user entered it (e.g. "2 cups flour, sifted"). **Required.** This is the source of truth and the value displayed in lists/views and returned in the iOS API contract.
- `name` — the food itself, no amount/unit (e.g. "flour"). Optional. Display `raw` until parsing finishes and whenever the parsed fields would lose a measure such as “a handful”.
- `amount`, `amount_max` — numeric quantity; `amount_max` is the upper bound for ranges ("2-3 cloves").
- `unit` — best-effort lowercased unit string (open vocabulary)
- `note` — qualifier ("chopped", "to taste", "optional")
- `canonical_name` — concise lowercase English food identity used for matching across languages; limited to ASCII letters, digits, and single spaces, and never used in place of the original-language display name
- `canonical_unit` — language-independent unit from `Llm::IngredientInstructions::UNITS`, or `nil` when no supported equivalent exists
- `category` — stable shopping category from `Llm::IngredientInstructions::CATEGORIES`
- `enrichment_version` — version of the normalization instructions that successfully enriched the row

`Ingredient#parsed?` remains a legacy display-oriented check for an amount or unit. Pipeline completion uses `Ingredient#needs_enrichment?`, which checks the version, canonical name and category. This allows quantity-less ingredients such as "salt to taste" to be complete and makes old rows eligible for reprocessing when the enrichment contract changes.

## Replacing ingredients

For edits, use `recipe.update!(ingredient_lines: lines)`. The save replaces the rows and queues `ParseRecipeIngredientsJob` after commit. Passing `nil` preserves the old rows. An empty array removes them.

Imports use `apply_extracted_attributes!` and `replace_ingredients_from_hashes` to retain quantities and other fields already extracted.

## Parsing pipeline

Free-form strings → structured fields runs through `IngredientParser`:

1. `IngredientParser.call(strings)` makes a single batched LLM call (`Llm::IngredientSchema` × N) and returns an array of hashes aligned to the input order via the echoed `raw` field. `Llm::IngredientInstructions` supplies the same parsing, normalization, and category instructions used by full-recipe LLM extraction.
2. The parser is resilient: timeouts, RubyLLM errors, and unexpected exceptions all fall back to `{ name: raw, raw: raw }` so callers always get one entry per input.
3. `ParseRecipeIngredientsJob` calls the parser for rows where `needs_enrichment?` is true, then updates parsed and canonical fields on the existing rows. It does not change `raw` or `position`. A failed/fallback parse remains unversioned and retryable.

Extractors (`JsonLdExtractor`, `LlmExtractor`, `RecipeImageLlmService`, `YoutubeVideoExtractor`) populate ingredient hashes during extraction. Import jobs call `apply_extracted_attributes!` and then enqueue `ParseRecipeIngredientsJob` so structured fields land even when the upstream source only has raw lines.

Full-recipe LLM extraction can satisfy the enrichment contract in its initial call. JSON-LD and other raw-only extraction paths are enriched by the follow-up job. To queue old or incomplete production rows after deploying a new enrichment version, run:

```bash
bin/rails ingredients:enqueue_enrichment
```

## API contract

`Api::V1::RecipesController#recipe_detail_json` preserves backwards compatibility
for both recipe detail and batch responses:

- `ingredients` — array of strings (the `raw` lines, in `position` order). iOS clients depend on this.
- `structured_ingredients` — array of objects with `raw`, `name`, `amount`, `amount_max`, `unit`, `note`, `canonical_name`, `canonical_unit`, `category`, `enrichment_version`, and `shopping_default_included`. The enrichment fields are optional for backward compatibility. Clients treat an absent or null `shopping_default_included` as true.

`PATCH /api/v1/recipes/:id` maps its `ingredients` array to `ingredient_lines`. See [Adding a recipe to the shopping list](shopping-list.md#adding-a-recipe) for scaling and staple selection.
