class RecipeImportEvent < ApplicationRecord
  SOURCE_TYPES = %w[url content text image legacy].freeze

  belongs_to :user
  belongs_to :recipe, optional: true

  validates :source_type, presence: true, inclusion: { in: SOURCE_TYPES }
end
