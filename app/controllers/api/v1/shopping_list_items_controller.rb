module Api
  module V1
    class ShoppingListItemsController < BaseController
      before_action :cleanup_stale_checked_items, only: [ :index ]

      def index
        unchecked = current_cookbook.shopping_list_items.unchecked.order(created_at: :desc)
        checked = current_cookbook.shopping_list_items.checked.order(checked_at: :desc)
        items = unchecked + checked

        render json: items.map { |item| ShoppingListItemSerializer.new(item).as_json }
      end

      def create
        # Older apps cannot identify which groceries the cook saw.
        if ActiveModel::Type::Boolean.new.cast(params[:clear_existing])
          return render_api_error "invalid_shopping_items", error: "Update the app or keep the current list.", status: :unprocessable_entity
        end

        removals = params.fetch(:remove_client_ids, [])
        result = ShoppingList::UpsertItems.new(
          user: current_user, cookbook: current_cookbook,
          items: submitted_items, remove_client_ids: removals
        ).call

        unless result.success?
          first_error = result.errors.first
          return render_api_error "invalid_shopping_items", error: first_error[:error], errors: result.errors, status: :unprocessable_entity
        end

        # A reviewed list may have changed on another device since it was shown.
        items = removals.any? ? current_cookbook.shopping_list_items.reload : result.items
        render json: items.map { |item| ShoppingListItemSerializer.new(item).as_json }, status: :created
      end

      def update
        item = current_cookbook.shopping_list_items.find(params[:id])

        if params.key?(:checked_at)
          if params[:checked_at].blank?
            item.checked_at = nil
          else
            item.checked_at = Time.iso8601(params[:checked_at])
          end
        elsif params.key?(:checked)
          checked = ActiveModel::Type::Boolean.new.cast(params[:checked])
          item.checked_at = checked ? Time.current : nil
        else
          return render_api_error "invalid_request", error: "checked or checked_at is required", status: :unprocessable_entity
        end

        if params.key?(:created_at) && params[:created_at].present?
          item.created_at = Time.iso8601(params[:created_at])
        end

        newly_checked = item.checked_at.present? && item.checked_at_was.nil?
        item.save!
        begin
          record_cooked(item) if newly_checked
        rescue StandardError => error
          Rails.logger.error("Failed to record cooked engagement for item #{item.id}: #{error.message}")
        end
        render json: ShoppingListItemSerializer.new(item).as_json
      rescue ArgumentError
        render_api_error "invalid_request", error: "Invalid checked_at format", status: :unprocessable_entity
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Shopping list item not found", status: :not_found
      rescue ActiveRecord::RecordInvalid
        render_api_error "update_failed", error: "Could not update item", status: :unprocessable_entity
      end

      def destroy
        item = current_cookbook.shopping_list_items.find(params[:id])
        item.destroy!
        head :no_content
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Shopping list item not found", status: :not_found
      rescue ActiveRecord::RecordNotDestroyed
        render_api_error "delete_failed", error: "Could not delete item", status: :unprocessable_entity
      end

      def destroy_all
        current_cookbook.shopping_list_items.find_each(&:destroy!)
        head :no_content
      rescue ActiveRecord::RecordNotDestroyed
        render_api_error "delete_failed", error: "Could not delete all items", status: :unprocessable_entity
      end

      private

      def submitted_items
        items = params.fetch(:items) { [ params[:item] ].compact }
        unless items.is_a?(Array) && items.all?(ActionController::Parameters)
          raise ActionController::ParameterMissing, :items
        end

        items.map do |item|
          item.permit(:client_id, :name, :details, :checked_at, :source_recipe_id, :category, :canonical_name).to_h.symbolize_keys
        end
      end

      # Ingredients from a recipe added to the list and then checked off is the app's
      # inference that the recipe was cooked. It misses cooking from ingredients
      # already at home; that is accepted.
      def record_cooked(item)
        return if item.source_recipe_id.blank?

        recipe = current_cookbook.recipes.find_by(id: item.source_recipe_id)
        return if recipe.nil?

        RecipeEngagement.mark_cooked!(recipe: recipe)
      end

      def cleanup_stale_checked_items
        ShoppingListItem.cleanup_stale_checked_for(current_cookbook)
      end
    end
  end
end
