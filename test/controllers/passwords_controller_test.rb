require "test_helper"

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = User.take }

  test "new" do
    get new_password_path
    assert_response :success
  end

  test "create" do
    post passwords_path, params: { email_address: @user.email_address }
    assert_enqueued_email_with PasswordsMailer, :reset, args: [ @user ]
    assert_redirected_to new_session_path

    follow_redirect!
    assert_notice "reset instructions sent"
  end

  test "create for an unknown user redirects but sends no mail" do
    post passwords_path, params: { email_address: "missing-user@example.com" }
    assert_enqueued_emails 0
    assert_redirected_to new_session_path

    follow_redirect!
    assert_notice "reset instructions sent"
  end

  test "create with non-string email_address does not raise" do
    post passwords_path, params: { email_address: { nested: "value" } }
    assert_enqueued_emails 0
    assert_redirected_to new_session_path

    post passwords_path, params: { email_address: [ @user.email_address ] }
    assert_enqueued_emails 0
    assert_redirected_to new_session_path
  end

  test "edit" do
    get edit_password_path(@user.password_reset_token)
    assert_response :success
  end

  test "edit with invalid password reset token" do
    get edit_password_path("invalid token")
    assert_redirected_to new_password_path

    follow_redirect!
    assert_notice "reset link is invalid"
  end

  test "update" do
    assert_changes -> { @user.reload.password_digest } do
      put password_path(@user.password_reset_token), params: { password: "new-password1", password_confirmation: "new-password1" }
      assert_redirected_to new_session_path
    end

    follow_redirect!
    assert_notice "Password has been reset"
  end

  test "update revokes sessions, active API tokens, and pending Apple auth transactions" do
    session = @user.sessions.create!(user_agent: "Browser", ip_address: "127.0.0.1")
    token_record, raw_token = ApiToken.generate_for(@user, name: "iPhone")
    transaction, = AppleAuthTransaction.start!(code_challenge: "A" * 43, callback: "release")
    transaction.authorize!(user: @user)

    put password_path(@user.password_reset_token), params: {
      password: "new-strong-password",
      password_confirmation: "new-strong-password"
    }

    assert_redirected_to new_session_path
    assert_nil Session.find_by(id: session.id)
    assert_predicate token_record.reload, :revoked?
    assert_predicate transaction.reload.consumed_at, :present?

    get api_v1_recipes_url, headers: { "Authorization" => "Bearer #{raw_token}" }, as: :json
    assert_response :unauthorized
  end

  test "update rejects passwords shorter than 12 characters without revoking credentials" do
    token_record, = ApiToken.generate_for(@user, name: "iPhone")
    reset_token = @user.password_reset_token

    assert_no_changes -> { @user.reload.password_digest } do
      put password_path(reset_token), params: { password: "short-pass1", password_confirmation: "short-pass1" }
      assert_redirected_to edit_password_path(reset_token)
    end

    assert_not token_record.reload.revoked?
  end

  test "update with non matching passwords" do
    token = @user.password_reset_token
    assert_no_changes -> { @user.reload.password_digest } do
      put password_path(token), params: { password: "no", password_confirmation: "match" }
      assert_redirected_to edit_password_path(token)
    end

    follow_redirect!
    assert_notice "Passwords did not match"
  end

  test "an OAuth-only user can set a password" do
    user = Identity.authenticate!(
      provider: "google",
      uid: "password-reset-oauth-user",
      email: "oauth-reset@example.com",
      email_verified: true
    )

    put password_path(user.password_reset_token), params: {
      password: "new-password",
      password_confirmation: "new-password"
    }

    assert_redirected_to new_session_path
    assert user.reload.authenticate("new-password")
  end

  test "an OAuth-only user cannot complete password reset with a blank password" do
    user = Identity.authenticate!(
      provider: "google",
      uid: "blank-password-reset-oauth-user",
      email: "blank-oauth-reset@example.com",
      email_verified: true
    )
    token = user.password_reset_token

    put password_path(token), params: { password: "", password_confirmation: "" }

    assert_redirected_to edit_password_path(token)
    assert_nil user.reload.password_digest
  end

  private
    def assert_notice(text)
      assert_select "div", /#{text}/
    end
end
