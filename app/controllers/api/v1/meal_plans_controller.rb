module Api
  module V1
    class MealPlansController < BaseController
      skip_before_action :set_current_cookbook!
      before_action :set_nested_cookbook!

      def index
        from = parse_date_param(params[:from])
        to = parse_date_param(params[:to])
        if from.nil? || to.nil?
          return render_api_error "invalid_request", error: "Invalid date format. Use YYYY-MM-DD.", status: :bad_request
        end

        meal_plans = current_cookbook.meal_plans
          .where(date: from..to)
          .includes(entries: [ :recipe, { recipe: { cover_image_attachment: :blob } }, :proposed_by_user, :votes ])
          .order(:date)

        render json: meal_plans.map { |mp| MealPlanSerializer.new(mp, current_user: current_user).as_json }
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
    end
  end
end
