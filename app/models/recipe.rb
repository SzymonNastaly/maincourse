class Recipe < ApplicationRecord
  # Enums
  enum :import_status, { pending: 0, completed: 1, failed: 2 }
  IMPORT_PLACEHOLDER_NAME = "Importing…"
  validates :import_error_code, inclusion: { in: ApiErrorContract::DEFINITIONS.fetch("imports").keys }, allow_nil: true

  # Associations
  belongs_to :cookbook
  belongs_to :user, optional: true
  has_many :recipe_tags, dependent: :destroy
  has_many :tags, through: :recipe_tags
  has_many :shopping_list_items, foreign_key: :source_recipe_id, dependent: :nullify
  has_many :meal_plan_entries, dependent: :restrict_with_error
  has_many :ingredients, -> { order(:position) }, dependent: :destroy, inverse_of: :recipe
  has_many :recipe_engagements, dependent: :delete_all
  has_many :notification_deliveries, dependent: :nullify
  has_many :recipe_saves,
    class_name: "RecipeSave",
    foreign_key: :saved_recipe_id,
    dependent: :nullify,
    inverse_of: :saved_recipe

  # Keeps the web UI live: other members of a shared cookbook see new recipes,
  # and an import that finishes in the background replaces its own spinner card.
  broadcasts_refreshes_to :cookbook

  # Timers point at text inside the steps, so edited steps lose their timers at
  # once and get reparsed after commit. The condition is the recipe's state,
  # not "instructions just changed", so a recipe saved twice in one
  # transaction, or one a failed parse left behind, is still picked up.
  before_save :clear_instruction_timers, if: :will_save_change_to_instructions?
  after_commit :enqueue_timer_parse, on: %i[create update], if: :needs_timers?

  # Raw ingredient lines replace the rows inside the save's transaction, and
  # parsing is enqueued only once that transaction commits. nil leaves the rows.
  attr_reader :ingredient_lines
  after_save :write_ingredient_lines, unless: -> { ingredient_lines.nil? }
  after_commit :enqueue_ingredient_parse, on: %i[create update], if: -> { @ingredient_lines_written }

  scope :needing_timers, -> {
    where("json_array_length(instructions) > 0")
      .where("timers_version IS NULL OR timers_version != ?", Llm::TimerInstructions::VERSION)
  }

  # Narrows the current scope to recipes whose name, steps or ingredient lines
  # contain `query`, ignoring case and accents. Matches in Ruby because
  # SearchFold has no SQL form shared by SQLite and Postgres, and one user's
  # cookbooks are small enough to scan.
  def self.search(query)
    term = SearchFold.call(query.to_s.strip)
    return all if term.blank?

    ingredients = Ingredient.where(recipe_id: select(:id)).pluck(:recipe_id, :raw).group_by(&:first)
    ids = pluck(:id, :name, :instructions).filter_map do |id, name, instructions|
      texts = [ name, *Array(instructions), *ingredients.fetch(id, []).map(&:last) ]
      id if texts.any? { |text| SearchFold.call(text.to_s).include?(term) }
    end
    where(id: ids)
  end

  def ingredient_lines=(lines)
    @ingredient_lines = lines&.then { |list| Array(list).map { |line| line.to_s.strip }.compact_blank }
  end

  # Replace the ingredient rows from an array of structured hashes
  # (as returned by the recipe extraction LLM call). Each hash should
  # have at least `:raw`. Falls back to `name` if `raw` is missing.
  # If the entry has structured fields, they are persisted directly.
  def replace_ingredients_from_hashes(entries)
    cleaned = Array(entries).filter_map do |entry|
      hash = entry.is_a?(Hash) ? entry.symbolize_keys : { raw: entry.to_s, name: entry.to_s }
      raw = hash[:raw].to_s.strip.presence || hash[:name].to_s.strip
      next nil if raw.blank?
      hash.merge(raw: raw, name: hash[:name].to_s.strip.presence || raw)
    end

    transaction do
      ingredients.destroy_all
      cleaned.each_with_index do |hash, idx|
        ingredients.create!(
          position: idx,
          raw: hash[:raw],
          name: hash[:name],
          amount: hash[:amount],
          amount_max: hash[:amount_max],
          unit: hash[:unit].to_s.strip.presence,
          note: hash[:note].to_s.strip.presence,
          canonical_name: hash[:canonical_name].to_s.strip.presence,
          canonical_unit: hash[:canonical_unit].to_s.strip.presence,
          category: hash[:category].to_s.strip.presence,
          enrichment_version: hash[:enrichment_version]
        )
      end
    end
  end

  # Apply extracted recipe attributes (from RecipeImporter result). Splits
  # ingredients from the rest and persists each appropriately.
  def apply_extracted_attributes!(attrs)
    attrs = attrs.to_h.symbolize_keys
    ingredient_entries = attrs.delete(:ingredients)
    update!(attrs)
    replace_ingredients_from_hashes(ingredient_entries) if ingredient_entries
  end

  ALLOWED_IMAGE_TYPES = %w[
    image/jpeg
    image/png
    image/webp
    image/gif
    image/heic
    image/heif
    image/avif
  ].freeze

  COVER_IMAGE_VARIANTS = {
    thumb: :thumb,
    card: :card,
    hero: :hero
  }.freeze

  # File attachments
  has_one_attached :cover_image, dependent: :purge_later do |attachable|
    # Small thumbnails for compact list rows and meal plan pickers.
    attachable.variant :thumb, resize_to_limit: [ 320, 320 ], format: :webp, saver: { quality: 78 }
    # Medium-large artwork for recipe list cards on modern iPhones and iPads.
    attachable.variant :card, resize_to_limit: [ 1280, 960 ], format: :webp, saver: { quality: 82 }
    # Larger artwork for recipe detail hero images.
    attachable.variant :hero, resize_to_limit: [ 1800, 1350 ], format: :webp, saver: { quality: 85 }

    # Legacy aliases kept for compatibility with older callers.
    # TODO: Remove :thumbnail/:display once older iOS builds that still rely on the
    # legacy cover_image_url API contract are no longer supported.
    attachable.variant :thumbnail, resize_to_limit: [ 320, 320 ], format: :webp, saver: { quality: 78 }
    attachable.variant :display, resize_to_limit: [ 1800, 1350 ], format: :webp, saver: { quality: 85 }
  end
  has_one_attached :import_image, dependent: :purge_later

  # Scopes
  scope :favorited, -> { where(favorite: true) }

  # Validations
  validates :name, presence: true
  validate :acceptable_source_url, if: -> { source_url.present? }
  validate :acceptable_cover_image
  validate :acceptable_import_image

  before_validation :ensure_array_fields

  def needs_timers?
    instructions.present? && timers_version != Llm::TimerInstructions::VERSION
  end

  # One array of timers per step, empty until the steps have been parsed.
  def timers_by_step
    stored = Array(instruction_timers)
    Array(instructions).each_index.map { |index| Array(stored[index]) }
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id name source_url]
  end

  def cover_image_variant_url(variant)
    return nil unless cover_image.attached? && cover_image.variable?

    Rails.application.routes.url_helpers.rails_blob_path(
      cover_image.variant(variant),
      only_path: true
    )
  end

  def cover_image_urls
    return nil unless cover_image.attached? && cover_image.variable?

    COVER_IMAGE_VARIANTS.transform_values do |variant|
      cover_image_variant_url(variant)
    end
  end

  private

  # `name` is left nil until ParseRecipeIngredientsJob fills the structured
  # fields; consumers fall back to `raw` for display.
  def write_ingredient_lines
    ingredients.destroy_all
    ingredient_lines.each_with_index { |raw, position| ingredients.create!(position:, raw:) }
    @ingredient_lines = nil
    @ingredient_lines_written = true
  end

  def enqueue_ingredient_parse
    @ingredient_lines_written = false
    ParseRecipeIngredientsJob.perform_later(id)
  end

  def ensure_array_fields
    self.instructions ||= []
  end

  def clear_instruction_timers
    self.instruction_timers = []
    self.timers_version = nil
  end

  # Timers are best effort: a failed enqueue must never fail a saved recipe.
  def enqueue_timer_parse
    ParseInstructionTimersJob.perform_later(id)
  rescue StandardError => error
    Rails.logger.error("[Recipe] could not enqueue timer parsing for #{id}: #{error.message}")
  end

  def acceptable_source_url
    uri = URI.parse(source_url)
    unless uri.is_a?(URI::HTTP) && uri.host.present?
      errors.add(:source_url, "must be a valid http or https URL")
    end
  rescue URI::InvalidURIError
    errors.add(:source_url, "must be a valid http or https URL")
  end

  def acceptable_cover_image
    return unless cover_image.attached?

    if cover_image.blob.byte_size > 15.megabytes
      errors.add(:cover_image, "is too big (max 15MB)")
    end

    if attachment_changes["cover_image"].present? && !ALLOWED_IMAGE_TYPES.include?(cover_image.blob.content_type)
      errors.add(:cover_image, "must be a supported image (JPEG, PNG, WebP, GIF, HEIC, HEIF, or AVIF)")
    end
  end

  def acceptable_import_image
    return unless import_image.attached?

    if import_image.blob.byte_size > 15.megabytes
      errors.add(:import_image, "is too big (max 15MB)")
    end

    unless ALLOWED_IMAGE_TYPES.include?(import_image.blob.content_type)
      errors.add(:import_image, "must be a supported image (JPEG, PNG, WebP, GIF, HEIC, HEIF, or AVIF)")
    end
  end
end
