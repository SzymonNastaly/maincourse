module Oauth
  class AppleTokenRevoker
    def self.call(user)
      revoke_tokens(refresh_tokens_for(user))
    end

    def self.refresh_tokens_for(user)
      tokens = []
      user.identities.apple.find_each do |identity|
        begin
          identity.apple_refresh_tokens.each do |client_id, refresh_token|
            tokens << {
              refresh_token:,
              client_id:,
              context: { identity_id: identity.id }
            }
          end
        rescue StandardError => error
          Rails.error.report(error, handled: true, context: { identity_id: identity.id })
        end
      end
      tokens
    end

    def self.refresh_tokens_for!(user)
      tokens = []
      user.identities.apple.find_each do |identity|
        identity.apple_refresh_tokens.each do |client_id, refresh_token|
          tokens << {
            refresh_token:,
            client_id:,
            context: { identity_id: identity.id }
          }
        end
      end
      tokens
    end

    def self.revoke_tokens(tokens)
      Array(tokens).each do |entry|
        revoke(
          refresh_token: entry.fetch(:refresh_token),
          client_id: entry.fetch(:client_id),
          context: entry.fetch(:context, {})
        )
      end
    end

    def self.revoke(refresh_token:, client_id:, context: {})
      AppleClient.new.revoke!(
        refresh_token:,
        client_id:
      )
    rescue StandardError => error
      Rails.error.report(error, handled: true, context:)
    end
  end
end
