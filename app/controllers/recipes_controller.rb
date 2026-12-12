class RecipesController < ApplicationController
  before_action :require_cookbook
  before_action :set_recipe, only: %i[show edit update destroy move]
  rescue_from ImportLimitable::LimitReached, with: :redirect_to_import_limit

  SORTS = {
    "recent" => { label: "web.sort_recent", order: { updated_at: :desc } },
    "name" => { label: "web.name", order: { name: :asc } },
    "oldest" => { label: "web.sort_oldest", order: { created_at: :asc } }
  }.freeze

  DEFAULT_SORT = "recent".freeze

  ALLOWED_IMAGE_TYPES = %w[
    image/jpeg
    image/png
    image/webp
    image/gif
    image/heic
    image/heif
    image/avif
  ].freeze

  helper_method :sort_option

  def index
    scope = current_cookbook.recipes.with_attached_cover_image.includes(:tags)

    # Failed imports never appear in the grid; they surface as dismissible
    # banners so a broken import cannot quietly pollute the library.
    @failed_imports = scope.failed.order(created_at: :desc)

    @recipes = scope.where.not(import_status: :failed)
    @active_tag = Tag.find_by(slug: params[:tag]) if params[:tag].present?
    @recipes = @recipes.joins(:tags).where(tags: { id: @active_tag.id }) if @active_tag
    @recipes = @recipes.order(sort_option.fetch(:order))

    @tags = Tag.for_cookbook(current_cookbook)
  end

  def show
    @ingredients = @recipe.ingredients.to_a
    @other_cookbooks = available_cookbooks.reject { |cookbook| cookbook.id == current_cookbook.id }
    @shopping_list = current_cookbook.shopping_list_items.unchecked.includes(:source_recipe).order(:created_at, :id)
  end

  def new
    @recipe = current_cookbook.recipes.new(servings: 2)
  end

  def create
    @recipe = current_cookbook.recipes.new(recipe_params)
    @recipe.user = Current.user

    if @recipe.save
      redirect_to @recipe, notice: t("web.flash.recipe_saved")
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @recipe.update(recipe_params)
      redirect_to @recipe, notice: t("web.flash.recipe_updated")
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @recipe.destroy
      redirect_to recipes_path, notice: t("web.flash.recipe_deleted"), status: :see_other
    else
      redirect_to @recipe, alert: @recipe.errors.full_messages.to_sentence.presence || t("web.flash.cannot_delete_recipe")
    end
  end

  # PATCH /recipes/:id/move
  def move
    destination = available_cookbooks.find { |cookbook| cookbook.id == params[:cookbook_id].to_i }

    if destination.nil? || destination.id == @recipe.cookbook_id
      return redirect_back fallback_location: recipes_path, alert: t("web.flash.pick_different_cookbook")
    end

    Recipes::Move.call(
      recipe: @recipe,
      destination_cookbook: destination,
      expected_cookbook: @recipe.cookbook,
      user: Current.user
    )
    redirect_to recipes_path, notice: t("web.flash.moved_to", name: destination.name)
  rescue Recipes::Move::Unauthorized
    redirect_to recipes_path, alert: t("web.flash.recipe_unavailable")
  end

  # POST /recipes/import — a link
  def import
    url = params[:url].to_s.strip
    return redirect_to recipes_path, alert: t("web.flash.paste_link") if url.blank?

    Recipes::Import.start(user: Current.user, cookbook: current_cookbook, url:)
    redirect_to recipes_path, notice: t("web.flash.importing")
  rescue Recipes::Import::InvalidUrl
    redirect_to recipes_path, alert: t("web.flash.invalid_import_url")
  end

  # POST /recipes/import_photo — an upload or a camera capture
  def import_photo
    image = params[:image]
    if (error = validate_import_image(image))
      return redirect_to recipes_path, alert: error
    end

    placeholder = Current.user.within_import_limit(source_type: "image") do
      current_cookbook.recipes.create!(name: Recipe::IMPORT_PLACEHOLDER_NAME, import_status: :pending, user: Current.user)
    end
    placeholder.import_image.attach(image)
    unless placeholder.import_image.attached? && placeholder.valid?
      RecipeImportEvent.where(recipe_id: placeholder.id).delete_all
      placeholder.destroy
      return redirect_to recipes_path, alert: t("web.flash.image_must_be_image")
    end

    RecipeImageExtractJob.perform_later(Current.user.id, placeholder.id)
    redirect_to recipes_path, notice: t("web.flash.reading_photo")
  end

  private

  # Search spans every cookbook the user belongs to, so opening a result may
  # mean the recipe lives in the other one. Follow it and switch, rather than
  # dead-ending on a 404.
  def set_recipe
    @recipe = Recipe.where(cookbook_id: available_cookbooks.map(&:id))
                    .includes(:tags, :ingredients)
                    .find(params[:id])

    switch_cookbook(@recipe.cookbook) unless @recipe.cookbook_id == current_cookbook.id
  rescue ActiveRecord::RecordNotFound
    redirect_to recipes_path, alert: t("web.flash.recipe_unavailable")
  end

  def sort_option
    SORTS.fetch(params[:sort], SORTS.fetch(DEFAULT_SORT))
  end

  def redirect_to_import_limit
    redirect_to pro_path, alert: t("web.flash.import_limit", count: User::FREE_MONTHLY_IMPORT_LIMIT)
  end

  def validate_import_image(image)
    return t("web.flash.choose_photo") if image.blank?
    return t("web.flash.not_image") unless uploaded_file?(image) && allowed_image_type?(image.content_type)
    return t("web.flash.image_too_big") if image.respond_to?(:size) && image.size > 15.megabytes

    nil
  end

  def uploaded_file?(value)
    value.is_a?(ActionDispatch::Http::UploadedFile) || value.is_a?(Rack::Test::UploadedFile)
  end

  def allowed_image_type?(content_type)
    types = defined?(Recipe::ALLOWED_IMAGE_TYPES) ? Recipe::ALLOWED_IMAGE_TYPES : ALLOWED_IMAGE_TYPES
    types.include?(content_type.to_s.downcase)
  end
  def recipe_params
    @recipe_params ||= begin
      permitted = params.expect(
        recipe: [ :name, :notes, :servings, :prep_time, :cook_time, :source_url, :cover_image,
                  { tag_ids: [], ingredients: [], instructions: [] } ]
      )

      permitted[:instructions] = Array(permitted[:instructions]).map { |s| s.to_s.strip }.reject(&:blank?) if permitted.key?(:instructions)
      permitted[:tag_ids] = Array(permitted[:tag_ids]).reject(&:blank?) if permitted.key?(:tag_ids)
      permitted[:ingredient_lines] = permitted.delete(:ingredients) if permitted.key?(:ingredients)

      # Only permit actual uploaded files; drop untouched "" values (which Active Storage
      # treats as purge) and strings (which Active Storage treats as signed blob IDs).
      permitted.delete(:cover_image) unless uploaded_file?(permitted[:cover_image])

      permitted
    end
  end
end
