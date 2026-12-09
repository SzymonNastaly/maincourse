require "test_helper"

class UserTest < ActiveSupport::TestCase
  test "requires a password unless an OAuth identity is attached" do
    user = User.new(email_address: "passwordless@example.com")
    assert_not user.valid?
    assert user.errors.of_kind?(:password, :blank)

    user.identities.build(provider: "google", uid: "oauth-user", email: user.email_address)
    assert user.valid?
  end

  test "creates personal cookbook on user creation" do
    user = User.create!(email_address: "new@example.com", password: "password1234")

    assert_not_nil user.personal_cookbook
    assert user.personal_cookbook.personal?
    assert_equal "My Recipes", user.personal_cookbook.name
    assert user.personal_cookbook.default_name?
    assert user.personal_cookbook.owner?(user)
  end

  test "destroying user as collaborator removes membership but keeps cookbook" do
    owner = users(:one)
    collaborator = users(:two)

    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: owner, role: :owner)
    CookbookMembership.create!(cookbook: shared, user: collaborator, role: :collaborator)

    collaborator.destroy!

    assert Cookbook.exists?(shared.id), "Shared cookbook should still exist"
    assert_not CookbookMembership.exists?(user_id: collaborator.id, cookbook_id: shared.id)
  end

  test "destroying user who owns shared cookbook with no other members deletes it" do
    user = users(:one)
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: user, role: :owner)
    recipe = shared.recipes.create!(name: "Shared Recipe", user: user)

    user.destroy!

    assert_nil Cookbook.find_by(id: shared.id)
    assert_nil Recipe.find_by(id: recipe.id)
  end

  test "destroying user who owns shared cookbook with collaborators transfers ownership" do
    owner = users(:one)
    collaborator = users(:two)
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: owner, role: :owner)
    CookbookMembership.create!(cookbook: shared, user: collaborator, role: :collaborator)
    recipe = shared.recipes.create!(name: "Shared Recipe", user: owner)

    owner.destroy!

    assert Cookbook.exists?(shared.id), "Shared cookbook should survive"
    assert Recipe.exists?(recipe.id), "Shared recipe should survive"
    assert_equal collaborator, shared.reload.owner
  end

  test "revoke_all_credentials! clears sessions, active API tokens, and unconsumed Apple auth transactions" do
    user = users(:one)
    session = user.sessions.create!(user_agent: "Test", ip_address: "127.0.0.1")
    active_token, raw_token = ApiToken.generate_for(user, name: "Phone")
    previously_revoked_at = 2.days.ago.change(usec: 0)
    revoked_token, = ApiToken.generate_for(user, name: "Old Phone")
    revoked_token.update_column(:revoked_at, previously_revoked_at)

    transaction, = AppleAuthTransaction.start!(code_challenge: "A" * 43, callback: "release")
    transaction.authorize!(user: user)

    user.revoke_all_credentials!

    assert_nil Session.find_by(id: session.id)
    assert_predicate active_token.reload, :revoked?
    assert_nil ApiToken.find_by_raw_token(raw_token)
    assert_equal previously_revoked_at, revoked_token.reload.revoked_at.change(usec: 0)
    assert_predicate transaction.reload.consumed_at, :present?
  end

  test "destroying user persists encrypted pending Apple revocations and enqueues revocation job" do
    user = users(:one)
    Identity.create!(
      user: user,
      provider: "apple",
      uid: "user-destroy-apple-uid",
      email: user.email_address,
      apple_refresh_tokens: {
        "app.hauptgang.ios" => "ios-refresh-token",
        "app.hauptgang.web" => "web-refresh-token"
      }
    )

    assert_difference "PendingAppleRevocation.count", 2 do
      assert_enqueued_with(job: RevokeAppleTokensJob) do
        user.destroy!
      end
    end

    records = PendingAppleRevocation.order(:client_id).to_a
    assert_equal [ "app.hauptgang.ios", "app.hauptgang.web" ], records.map(&:client_id)
    assert_equal [ "ios-refresh-token", "web-refresh-token" ], records.map(&:refresh_token)
  end

  test "rolled-back user destroy does not persist pending Apple revocations or enqueue job" do
    user = users(:one)
    Identity.create!(
      user: user,
      provider: "apple",
      uid: "user-rollback-apple-uid",
      email: user.email_address,
      apple_refresh_tokens: { "app.hauptgang.ios" => "rollback-refresh-token" }
    )

    assert_no_difference "PendingAppleRevocation.count" do
      assert_no_enqueued_jobs only: RevokeAppleTokensJob do
        ActiveRecord::Base.transaction do
          user.destroy!
          raise ActiveRecord::Rollback
        end
      end
    end

    assert User.exists?(user.id)
  end
end
