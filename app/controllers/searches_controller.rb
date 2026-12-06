# Search spans every cookbook the user belongs to — unlike the rest of the web
# UI, which is scoped to the active cookbook. That matches the mockup's
# "3 results across Our Kitchen and My Recipes".
class SearchesController < ApplicationController
  RESULT_LIMIT = 60

  def show
    @query = params[:q].to_s.strip
    @cookbooks = available_cookbooks
    @results = @query.present? ? search : Recipe.none
  end

  private

  def search
    Recipe.where(cookbook_id: @cookbooks.map(&:id))
          .where.not(import_status: :failed)
          .search(@query)
          .with_attached_cover_image
          .includes(:cookbook)
          .order(updated_at: :desc)
          .limit(RESULT_LIMIT)
  end
end
