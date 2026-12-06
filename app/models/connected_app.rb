# An OAuth client the user has authorized and not disconnected. The only code
# outside the authorization server that reads Doorkeeper's tables.
ConnectedApp = Data.define(:id, :name, :redirect_host, :last_active_at) do
  # Newest activity first. Access tokens live an hour and every refresh mints a
  # new one, so the newest token's created_at is when the app was last active,
  # to within the hour.
  def self.for(user)
    last_active = Doorkeeper::AccessToken.active_for(user).group(:application_id).maximum(:created_at)
    Doorkeeper::Application.where(id: last_active.keys).map do |app|
      new(id: app.id, name: app.name, redirect_host: URI(app.redirect_uri.split.first).host,
        last_active_at: last_active.fetch(app.id))
    end.sort_by(&:last_active_at).reverse
  end

  # Revokes every token and code this app holds for this user. An id the user
  # never connected matches nothing.
  def self.disconnect(user:, id:)
    Doorkeeper::Application.revoke_tokens_and_grants_for(id, user)
  end
end
