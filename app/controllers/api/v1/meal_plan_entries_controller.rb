module Api
  module V1
    class MealPlanEntriesController < BaseController
      skip_before_action :set_current_cookbook!, only: :create
      before_action :set_nested_cookbook!, only: :create

      def create
        date = parse_date_param(params[:date])
        return render_api_error "invalid_request", error: "Invalid date format", status: :bad_request if date.nil?
        return render_api_error "not_found", error: "Recipe not found", status: :not_found unless current_cookbook.recipes.exists?(id: params[:recipe_id])

        meal_plan = find_or_create_meal_plan(date)
        outcome, created_recipe = add_entry_locked(meal_plan)
        render_create_outcome(outcome, meal_plan, date, created_recipe)
      rescue ActiveRecord::RecordInvalid => e
        render_api_error "invalid_request", error: e.message, status: :unprocessable_entity
      end

      def destroy
        entry = MealPlanEntry.find(params[:id])
        meal_plan = entry.meal_plan
        unless meal_plan.cookbook_id == current_cookbook.id
          return render_api_error "not_found", error: "Not found", status: :not_found
        end

        outcome = destroy_entry_locked(meal_plan, entry.id)
        render_destroy_outcome(outcome)
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Entry not found", status: :not_found
      end

      private

      def set_nested_cookbook!
        return unless current_user

        header_cookbook_id = request.headers["X-Cookbook-Id"]
        if header_cookbook_id.present? && header_cookbook_id.to_s.strip != params[:cookbook_id].to_s.strip
          return render_api_error "forbidden", error: "Cookbook header does not match route", status: :forbidden
        end

        @current_cookbook = current_user.cookbooks.find_by(id: params[:cookbook_id])
        render_api_error "forbidden", error: "Forbidden", status: :forbidden unless @current_cookbook
      end

      def parse_date_param(value)
        return nil unless value.is_a?(String) && value.present?

        Date.parse(value)
      rescue Date::Error, ArgumentError, TypeError
        nil
      end

      def find_or_create_meal_plan(date)
        current_cookbook.meal_plans.find_or_create_by!(date: date)
      rescue ActiveRecord::RecordNotUnique
        current_cookbook.meal_plans.find_by!(date: date)
      end

      def add_entry_locked(meal_plan)
        outcome = :ok
        created_recipe = nil

        meal_plan.with_lock do
          if meal_plan.selected?
            outcome = :finalized
            next
          end

          recipe = current_cookbook.recipes.find_by(id: params[:recipe_id])
          if recipe.nil?
            outcome = :not_found
            next
          end

          entry = meal_plan.entries.find_or_initialize_by(recipe: recipe)
          if entry.new_record?
            entry.proposed_by_user = current_user
            entry.save!
            outcome = :created
            created_recipe = recipe
          end
        end

        [ outcome, created_recipe ]
      end

      def render_create_outcome(outcome, meal_plan, date, created_recipe)
        case outcome
        when :finalized
          render_api_error "meal_plan_finalized", error: "Meal plan for this date has already been finalized", status: :unprocessable_entity
        when :not_found
          render_api_error "not_found", error: "Recipe not found", status: :not_found
        else
          notify_entry_added(created_recipe, date) if outcome == :created
          render json: MealPlanSerializer.new(meal_plan.reload, current_user: current_user).as_json,
                 status: (outcome == :created ? :created : :ok)
        end
      end

      def notify_entry_added(recipe, date)
        PendingNotification.record_event!(
          cookbook: current_cookbook,
          actor: current_user,
          category: :meal_plan_activity,
          event: { kind: "entry_added", recipe_name: recipe.name, date: date.iso8601 }
        )
      end

      def destroy_entry_locked(meal_plan, entry_id)
        meal_plan.with_lock do
          next :not_found unless meal_plan.cookbook_id == current_cookbook.id
          next :finalized if meal_plan.selected?

          locked_entry = meal_plan.entries.find_by(id: entry_id)
          next :not_found unless locked_entry

          locked_entry.destroy!
          :destroyed
        end
      end

      def render_destroy_outcome(outcome)
        case outcome
        when :finalized
          render_api_error "meal_plan_finalized", error: "Meal plan for this date has already been finalized", status: :unprocessable_entity
        when :not_found
          render_api_error "not_found", error: "Entry not found", status: :not_found
        else
          head :no_content
        end
      end
    end
  end
end
