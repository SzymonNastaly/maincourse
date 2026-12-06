module Recipes
  class Move
    class Unauthorized < StandardError; end

    def self.call(recipe:, destination_cookbook:, expected_cookbook: nil, user: nil)
      new(recipe:, destination_cookbook:, expected_cookbook:, user:).call
    end

    def initialize(recipe:, destination_cookbook:, expected_cookbook: nil, user: nil)
      @recipe = recipe
      @destination_cookbook = destination_cookbook
      @expected_cookbook = expected_cookbook
      @user = user
    end

    def call
      recipe.with_lock do
        old_cookbook_id = recipe.cookbook_id
        verify_authorization!(old_cookbook_id)
        next recipe if old_cookbook_id == destination_cookbook.id

        cleanup_cross_cookbook_references(old_cookbook_id)
        recipe.update!(cookbook: destination_cookbook)
        recipe
      end
    end

    private

    attr_reader :recipe, :destination_cookbook, :expected_cookbook, :user

    def verify_authorization!(old_cookbook_id)
      if expected_cookbook && old_cookbook_id != expected_cookbook.id
        raise Unauthorized, "Recipe moved concurrently"
      end

      return unless user

      source_ok = user.cookbook_memberships.exists?(cookbook_id: old_cookbook_id)
      dest_ok = user.cookbook_memberships.exists?(cookbook_id: destination_cookbook.id)
      raise Unauthorized, "Cookbook membership required" unless source_ok && dest_ok
    end

    def cleanup_cross_cookbook_references(old_cookbook_id)
      stale_entry_ids = MealPlanEntry
        .joins(:meal_plan)
        .where(recipe_id: recipe.id)
        .where.not(meal_plans: { cookbook_id: destination_cookbook.id })
        .pluck(:id)

      if stale_entry_ids.any?
        MealPlan
          .where(selected_entry_id: stale_entry_ids)
          .update_all(selected_entry_id: nil, selected_by_user_id: nil, selected_at: nil)

        MealPlanEntry.where(id: stale_entry_ids).destroy_all
      end

      ShoppingListItem
        .where(source_recipe_id: recipe.id)
        .where.not(cookbook_id: destination_cookbook.id)
        .update_all(source_recipe_id: nil)
    end
  end
end
