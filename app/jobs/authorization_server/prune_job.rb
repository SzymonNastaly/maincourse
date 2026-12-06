module AuthorizationServer
  # Runs daily. Ends connections nobody uses and deletes what is left behind:
  # spent tokens and codes, and clients that were registered but never
  # authorized or were disconnected. It is the only code that deletes clients.
  class PruneJob < ApplicationJob
    queue_as :default

    # A live connection refreshes at least hourly while in use, so its newest
    # token is far younger than this. Matches ApiToken::TOKEN_EXPIRY.
    IDLE = 90.days
    # Claude registers a client moments before the user sees the consent screen.
    ORPHAN_AFTER = 1.day

    def perform
      tokens = Doorkeeper::AccessToken
      grants = Doorkeeper::AccessGrant

      tokens.where(created_at: ...IDLE.ago).delete_all
      Doorkeeper::StaleRecordsCleaner.new(tokens).clean_revoked
      Doorkeeper::StaleRecordsCleaner.new(grants).clean_revoked
      Doorkeeper::StaleRecordsCleaner.new(grants).clean_expired(Doorkeeper.config.authorization_code_expires_in)

      # Every token left is live and every code left is minutes old, so a
      # client without either has no connection and no consent in progress.
      Doorkeeper::Application.where(created_at: ...ORPHAN_AFTER.ago)
        .where.missing(:access_tokens, :access_grants).destroy_all
    end
  end
end
