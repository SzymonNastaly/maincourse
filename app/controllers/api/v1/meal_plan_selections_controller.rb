module Api
  module V1
    class MealPlanSelectionsController < BaseController
      skip_before_action :set_current_cookbook!
      before_action :set_nested_cookbook!

      def update
        date = parse_date_param(params[:date])
        return render_api_error "invalid_request", error: "Invalid date format", status: :bad_request if date.nil?

        meal_plan = current_cookbook.meal_plans.find_by!(date: date)
        outcome = select_entry_locked(meal_plan)
        render_select_outcome(outcome, meal_plan)
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Meal plan or entry not found", status: :not_found
      end

      def destroy
        date = parse_date_param(params[:date])
        return render_api_error "invalid_request", error: "Invalid date format", status: :bad_request if date.nil?

        meal_plan = current_cookbook.meal_plans.find_by!(date: date)
        meal_plan.with_lock do
          next unless meal_plan.selected?

          meal_plan.update!(selected_entry: nil, selected_by_user: nil, selected_at: nil)
        end

        render json: MealPlanSerializer.new(meal_plan.reload, current_user: current_user).as_json
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Meal plan not found", status: :not_found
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

      def select_entry_locked(meal_plan)
        meal_plan.with_lock do
          entry = meal_plan.entries.joins(:recipe)
                           .where(recipes: { cookbook_id: meal_plan.cookbook_id })
                           .find_by(id: params[:entry_id])
          next :not_found if entry.nil?

          if meal_plan.selected?
            next(meal_plan.selected_entry_id == entry.id ? :ok : :conflict)
          end

          meal_plan.update!(
            selected_entry: entry,
            selected_by_user: current_user,
            selected_at: Time.current
          )
          :ok
        end
      end

      def render_select_outcome(outcome, meal_plan)
        case outcome
        when :not_found
          render_api_error "not_found", error: "Meal plan or entry not found", status: :not_found
        when :conflict
          render_api_error "meal_plan_selection_conflict", error: "A different recipe has already been selected for this date", status: :conflict
        else
          render json: MealPlanSerializer.new(meal_plan.reload, current_user: current_user).as_json
        end
      end
    end
  end
end
