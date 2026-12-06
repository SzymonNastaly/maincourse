module Api
  module V1
    class MealPlanVotesController < BaseController
      before_action :set_entry

      def create
        meal_plan = @entry.meal_plan
        outcome, created = create_vote_locked(meal_plan)
        render_vote_outcome(outcome, meal_plan, notify: created)
      rescue ActiveRecord::RecordInvalid => e
        render_api_error "invalid_request", error: e.message, status: :unprocessable_entity
      end

      def destroy
        meal_plan = @entry.meal_plan
        outcome = destroy_vote_locked(meal_plan)
        render_vote_outcome(outcome, meal_plan, notify: false)
      end

      private

      def set_entry
        @entry = MealPlanEntry.find(params[:meal_plan_entry_id])
        meal_plan = @entry.meal_plan

        unless meal_plan.cookbook_id == current_cookbook.id
          render_api_error "not_found", error: "Not found", status: :not_found
        end
      rescue ActiveRecord::RecordNotFound
        render_api_error "not_found", error: "Entry not found", status: :not_found
      end

      def create_vote_locked(meal_plan)
        outcome = :ok
        created = false

        meal_plan.with_lock do
          unless valid_entry_in_cookbook?(meal_plan)
            outcome = :not_found
            next
          end

          if meal_plan.selected?
            outcome = :finalized
            next
          end

          vote = @entry.votes.find_or_create_by!(user: current_user)
          created = vote.previously_new_record?
        end

        [ outcome, created ]
      end

      def destroy_vote_locked(meal_plan)
        meal_plan.with_lock do
          next :not_found unless valid_entry_in_cookbook?(meal_plan)
          next :finalized if meal_plan.selected?

          @entry.votes.find_by(user: current_user)&.destroy!
          :ok
        end
      end

      def valid_entry_in_cookbook?(meal_plan)
        meal_plan.cookbook_id == current_cookbook.id &&
          meal_plan.entries.joins(:recipe)
            .where(id: @entry.id, recipes: { cookbook_id: meal_plan.cookbook_id })
            .exists?
      end

      def render_vote_outcome(outcome, meal_plan, notify:)
        case outcome
        when :not_found
          render_api_error "not_found", error: "Entry not found", status: :not_found
        when :finalized
          render_api_error "meal_plan_finalized", error: "Meal plan has already been finalized", status: :unprocessable_entity
        else
          notify_vote if notify
          render json: MealPlanSerializer.new(meal_plan.reload, current_user: current_user).as_json
        end
      end

      def notify_vote
        PendingNotification.record_event!(
          cookbook: current_cookbook,
          actor: current_user,
          category: :meal_plan_activity,
          event: { kind: "vote", recipe_name: @entry.recipe.name }
        )
      end
    end
  end
end
