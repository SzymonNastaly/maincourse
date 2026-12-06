class User < ApplicationRecord
  include ImportLimitable

  has_secure_password validations: false
  has_many :sessions, dependent: :destroy
  has_many :api_tokens, dependent: :destroy
  has_many :apple_auth_transactions, dependent: :delete_all
  has_many :identities, dependent: :destroy
  has_many :device_tokens, dependent: :destroy
  has_many :cookbook_memberships, dependent: :delete_all
  has_many :cookbooks, through: :cookbook_memberships
  has_many :recipes, dependent: :nullify
  has_many :recipe_import_events, dependent: :delete_all
  has_many :recipe_saves, class_name: "RecipeSave", dependent: :destroy
  has_many :shopping_list_items, dependent: :nullify
  has_many :recipe_engagements, dependent: :delete_all
  has_many :notification_deliveries, dependent: :delete_all
  has_many :oauth_access_grants, class_name: "Doorkeeper::AccessGrant", foreign_key: :resource_owner_id,
    dependent: :delete_all
  has_many :oauth_access_tokens, class_name: "Doorkeeper::AccessToken", foreign_key: :resource_owner_id,
    dependent: :delete_all

  normalizes :email_address, with: ->(email) { email.strip.downcase }
  normalizes :name, with: ->(name) { name.to_s.strip }

  validates :email_address, presence: true, uniqueness: true
  validates :name, length: { maximum: 50 }
  validates :communication_language, inclusion: { in: ->(_) { I18n.available_locales.map(&:to_s) } }
  validates :password, confirmation: true, allow_nil: true
  validates :password, length: { minimum: 12 }, unless: -> { password.nil? || password.empty? }
  validate :password_is_present_without_an_identity
  validate :password_is_within_bcrypt_limit
  validate :password_challenge_is_valid

  after_create :create_personal_cookbook!
  before_destroy :handle_owned_cookbooks!, prepend: true
  before_destroy :record_pending_apple_revocations!, prepend: true
  after_commit :enqueue_apple_token_revocations, on: :destroy

  # Language for email and other account-level messages. Chosen explicitly in
  # Settings; device registrations never change it.
  def communication_locale
    communication_language.to_sym
  end

  def personal_cookbook
    cookbooks.personal.first
  end

  def shared_cookbook
    cookbooks.shared.first
  end

  ACTIVITY_THROTTLE = 1.hour

  # Records that the user did something in the app. Throttled so an active session
  # does not write on every request. Returns true when it actually wrote.
  def touch_last_active!
    return false if last_active_at.present? && last_active_at > ACTIVITY_THROTTLE.ago

    update_column(:last_active_at, Time.current)
    true
  end

  def revoke_all_credentials!
    now = Time.current
    sessions.destroy_all
    api_tokens.active.update_all(revoked_at: now)
    apple_auth_transactions.where(consumed_at: nil).update_all(consumed_at: now)
    if defined?(Doorkeeper::AccessToken)
      Doorkeeper::AccessToken.where(resource_owner_id: id, revoked_at: nil).update_all(revoked_at: now)
      Doorkeeper::AccessGrant.where(resource_owner_id: id, revoked_at: nil).update_all(revoked_at: now)
    end
  end

  def disconnect_cable_sessions!
    ActionCable.server.remote_connections.where(current_user: self).disconnect(reconnect: false)
  end

  def self.ransackable_attributes(_auth_object = nil)
    %w[id email_address]
  end

  private

  def password_is_present_without_an_identity
    errors.add(:password, :blank) if password_digest.blank? && identities.empty?
  end

  def password_is_within_bcrypt_limit
    return unless password.present? && password.bytesize > ActiveModel::SecurePassword::MAX_PASSWORD_LENGTH_ALLOWED

    errors.add(:password, :password_too_long)
  end

  def password_challenge_is_valid
    return if password_challenge.nil?

    unless password_digest_was.present? && BCrypt::Password.new(password_digest_was).is_password?(password_challenge)
      errors.add(:password_challenge)
    end
  end

  def create_personal_cookbook!
    cookbook = Cookbook.create!(name: Cookbook::DEFAULT_NAME, personal: true, default_name: true)
    cookbook_memberships.create!(cookbook: cookbook, role: :owner)
  end

  def handle_owned_cookbooks!
    # Must run before dependent callbacks. For each owned cookbook:
    # - if other members exist, transfer ownership to the oldest remaining collaborator
    #   so their data survives (only personal cookbooks and solo shared cookbooks die).
    # - otherwise destroy the cookbook (cascading to recipes, shopping list, meal plans).
    cookbook_memberships.where(role: :owner).includes(:cookbook).find_each do |membership|
      cookbook = membership.cookbook
      successor = cookbook.cookbook_memberships
                          .where.not(user_id: id)
                          .order(:created_at)
                          .first

      if successor && !cookbook.personal?
        membership.destroy!
        successor.update!(role: :owner)
      else
        cookbook.destroy!
      end
    end
  end

  def record_pending_apple_revocations!
    @pending_apple_revocation_ids = []
    tokens = Oauth::AppleTokenRevoker.refresh_tokens_for!(self)
    return if tokens.empty?

    tokens.each do |entry|
      refresh_token = entry[:refresh_token]
      client_id = entry[:client_id]
      next if refresh_token.blank? || client_id.blank?

      revocation = PendingAppleRevocation.create!(refresh_token:, client_id:)
      @pending_apple_revocation_ids << revocation.id
    end
  end

  def enqueue_apple_token_revocations
    ids = @pending_apple_revocation_ids
    return if ids.blank?

    RevokeAppleTokensJob.perform_later(ids)
  rescue StandardError => error
    Rails.error.report(error, handled: true, context: { pending_apple_revocation_ids: ids })
  ensure
    @pending_apple_revocation_ids = nil
  end
end
