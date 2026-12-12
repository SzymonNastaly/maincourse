module ShoppingList
  class UpsertItems
    MAX_ITEMS_PER_REQUEST = 200
    MAX_CLIENT_ID_LENGTH = 100
    MAX_NAME_LENGTH = 200
    MAX_DETAILS_LENGTH = 500
    MAX_LOG_ERROR_LENGTH = 200

    Result = Data.define(:success?, :items, :errors)

    def initialize(user:, cookbook:, items:, remove_client_ids: [])
      @user = user
      @cookbook = cookbook
      @items = items
      @remove_client_ids = remove_client_ids
    end

    def call
      return invalid_batch("No items provided") if @items.empty?
      return invalid_batch("Too many items (maximum is #{MAX_ITEMS_PER_REQUEST})") if @items.size > MAX_ITEMS_PER_REQUEST
      return invalid_batch("Invalid removal IDs") unless valid_removals?

      created = []
      errors = []
      newly_added = []
      newly_checked = []

      ShoppingListItem.batching_enrichment do
        ActiveRecord::Base.transaction(requires_new: true) do
          if @remove_client_ids.any?
            @cookbook.shopping_list_items.unchecked.where(client_id: @remove_client_ids).destroy_all
          end

          @items.each do |item_params|
            client_id = item_params[:client_id]
            name = item_params[:name]

            if client_id.blank? || name.blank?
              errors << { client_id: safe_client_id(client_id), error: "client_id and name are required" }
              next
            end

            if (length_error = length_error_for(client_id, name, item_params[:details]))
              errors << { client_id: safe_client_id(client_id), error: length_error }
              next
            end

            source_recipe_id = resolve_source_recipe_id(item_params[:source_recipe_id])
            if item_params[:source_recipe_id].present? && source_recipe_id.nil?
              errors << { client_id: client_id, error: "Recipe not found" }
              next
            end

            item = upsert_item(client_id, name, source_recipe_id, item_params)
            if item.persisted? && item.errors.empty?
              created << item
              newly_added << item if item.previously_new_record?
              newly_checked << item if newly_checked?(item)
            else
              errors << { client_id: client_id, error: item.errors.full_messages.to_sentence }
            end
          end

          raise ActiveRecord::Rollback if errors.any?
        end
      end

      if errors.any?
        Result.new(success?: false, items: [], errors: errors)
      else
        notify_collaborators(newly_added)
        begin
          record_engagement(newly_added)
          record_cooked_engagement(newly_checked)
        rescue StandardError => error
          Rails.logger.error("Failed to record list-add engagement: #{error.class}: #{error.message.to_s.squish.truncate(MAX_LOG_ERROR_LENGTH)}")
        end
        Result.new(success?: true, items: created, errors: [])
      end
    end

    private

    def upsert_item(client_id, name, source_recipe_id, item_params)
      item = @cookbook.shopping_list_items.find_or_initialize_by(client_id: client_id)
      assign(item, name, source_recipe_id, item_params)
      # Postgres aborts the whole transaction on a constraint error raised outside a savepoint.
      ActiveRecord::Base.transaction(requires_new: true) { item.save }
      item
    rescue ActiveRecord::RecordNotUnique
      item = @cookbook.shopping_list_items.find_by!(client_id: client_id)
      assign(item, name, source_recipe_id, item_params)
      item.save
      item
    rescue ActiveRecord::InvalidForeignKey
      item = @cookbook.shopping_list_items.find_or_initialize_by(client_id: client_id)
      assign(item, nil, nil, item_params.merge(name: name))
      item.errors.add(:base, "Recipe not found")
      item
    end

    def assign(item, name, source_recipe_id, item_params)
      # A review creates fresh IDs. Seeing one again means a retry, and
      # another shopper may already have checked off the item.
      return if @remove_client_ids.any? && item.persisted?

      item.user = @user
      item.name = name || item_params[:name]
      item.details = item_params[:details].presence
      item.source_recipe_id = source_recipe_id
      item.checked_at = item_params[:checked_at].presence
      # Used only for a new or renamed item, so a replay never overwrites what
      # the server has worked out.
      item.category_hint = bounded_hint(item_params[:category])
      item.canonical_name_hint = bounded_hint(item_params[:canonical_name])
    end

    # True when this save transitioned checked_at from nil to present — including a
    # newly-created item that arrives already checked (the offline-sync batch-create
    # path). previous_changes is empty when nothing changed, so a re-sent
    # already-checked item (no transition) is correctly excluded.
    def newly_checked?(item)
      change = item.previous_changes["checked_at"]
      change.present? && change.first.nil? && item.checked_at.present?
    end

    def resolve_source_recipe_id(source_recipe_id)
      return nil if source_recipe_id.blank?
      return source_recipe_id if @cookbook.recipes.exists?(id: source_recipe_id)

      nil
    end

    def record_engagement(items)
      items.filter_map(&:source_recipe_id).uniq.each do |recipe_id|
        recipe = Recipe.find_by(id: recipe_id)
        next if recipe.nil?

        RecipeEngagement.mark_added_to_list!(recipe: recipe)
      end
    end

    def record_cooked_engagement(items)
      items.filter_map(&:source_recipe_id).uniq.each do |recipe_id|
        recipe = Recipe.find_by(id: recipe_id)
        next if recipe.nil?

        RecipeEngagement.mark_cooked!(recipe: recipe)
      end
    end

    def notify_collaborators(items)
      return if items.empty?

      PendingNotification.record_events!(
        cookbook: @cookbook,
        actor: @user,
        category: :shopping_list,
        events: items.map { |item| { name: item.name } }
      )
    end

    def invalid_batch(message)
      Result.new(success?: false, items: [], errors: [ { client_id: nil, error: message } ])
    end

    def valid_removals?
      @remove_client_ids.is_a?(Array) && @remove_client_ids.all? do |id|
        id.is_a?(String) && id.present? && id.length <= MAX_CLIENT_ID_LENGTH
      end
    end

    def length_error_for(client_id, name, details)
      if client_id.to_s.length > MAX_CLIENT_ID_LENGTH
        "client_id is too long (maximum is #{MAX_CLIENT_ID_LENGTH} characters)"
      elsif name.to_s.length > MAX_NAME_LENGTH
        "name is too long (maximum is #{MAX_NAME_LENGTH} characters)"
      elsif details.to_s.length > MAX_DETAILS_LENGTH
        "details is too long (maximum is #{MAX_DETAILS_LENGTH} characters)"
      end
    end

    def safe_client_id(client_id)
      return client_id if client_id.nil? || client_id.to_s.length <= MAX_CLIENT_ID_LENGTH

      client_id.to_s[0, MAX_CLIENT_ID_LENGTH]
    end

    def bounded_hint(value)
      value.to_s.length <= MAX_NAME_LENGTH ? value : nil
    end
  end
end
