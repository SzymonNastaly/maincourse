module Recipes
  class ShoppingListItemsController < ApplicationController
    before_action :require_cookbook

    def create
      recipe = current_cookbook.recipes.find(params[:recipe_id])
      selected = Array(params[:ingredient_ids]).to_set
      return redirect_to recipe, alert: t("web.flash.nothing_selected") if selected.empty?

      servings = Integer(params[:servings], exception: false)
      servings = nil unless servings&.positive?
      entries = ShoppingList::RecipeItems.for(recipe, servings: servings)
      items = entries.filter_map do |entry|
        next unless selected.include?(entry.ingredient.id.to_s)

        { client_id: SecureRandom.uuid, name: entry.name, details: entry.details, source_recipe_id: recipe.id }
      end

      # An edit can replace the ingredients while this dialog is open.
      return redirect_to recipe, alert: t("web.flash.list_update_failed") if items.size != selected.size

      result = ShoppingList::UpsertItems.new(
        user: Current.user, cookbook: current_cookbook, items: items,
        remove_client_ids: params.fetch(:remove_client_ids, [])
      ).call
      return redirect_to recipe, alert: t("web.flash.list_update_failed") unless result.success?

      redirect_to shopping_list_items_path,
                  notice: t("web.flash.items_added", count: items.size, name: recipe.name)
    rescue ActiveRecord::RecordNotFound
      redirect_to recipes_path, alert: t("web.flash.recipe_not_in_cookbook")
    end
  end
end
