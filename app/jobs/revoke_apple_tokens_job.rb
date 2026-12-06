class RevokeAppleTokensJob < ApplicationJob
  queue_as :default
  limits_concurrency to: 1, key: ->(*_args) { "revoke_apple_tokens" }

  MAX_ATTEMPTS = PendingAppleRevocation::MAX_ATTEMPTS
  MAX_AGE = PendingAppleRevocation::MAX_AGE

  def perform(revocation_ids = nil)
    scope = revocation_ids.present? ? PendingAppleRevocation.where(id: revocation_ids) : PendingAppleRevocation.all
    scope.find_each do |revocation|
      process_revocation(revocation)
    end
  end

  private

  def process_revocation(revocation)
    if revocation.attempts >= MAX_ATTEMPTS || expired?(revocation)
      revocation.delete
      return
    end

    Oauth::AppleClient.new.revoke!(
      refresh_token: revocation.refresh_token,
      client_id: revocation.client_id
    )
    revocation.delete
  rescue StandardError => error
    handle_failure(revocation, error)
  end

  def handle_failure(revocation, error)
    Rails.error.report(error, handled: true, context: { pending_apple_revocation_id: revocation.id })

    next_attempts = revocation.attempts + 1
    if next_attempts >= MAX_ATTEMPTS || expired?(revocation)
      revocation.delete
    else
      # Use update_columns so an unreadable encrypted token does not re-raise on validation
      # and block subsequent healthy revocations, and record only a safe error class category.
      revocation.update_columns(
        attempts: next_attempts,
        last_error: error.class.name,
        updated_at: Time.current
      )
    end
  end

  def expired?(revocation)
    revocation.created_at < MAX_AGE.ago
  end
end
