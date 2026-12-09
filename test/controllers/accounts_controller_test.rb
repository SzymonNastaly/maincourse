require "test_helper"

class AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as @user
  end

  test "requires authentication" do
    sign_out

    get account_path
    assert_redirected_to new_session_path

    delete account_path, params: { confirmation: "DELETE" }
    assert_redirected_to new_session_path
  end

  test "deletion needs the confirmation phrase" do
    assert_no_difference "User.count" do
      delete account_path, params: { confirmation: "delete" }
    end

    assert_equal "Type DELETE to confirm.", flash[:alert]
    assert_redirected_to account_path
  end

  test "deletion with the phrase removes the account, signs out, and queues durable Apple token revocation" do
    Identity.create!(
      user: @user,
      provider: "apple",
      uid: "web-delete-apple-uid",
      email: @user.email_address,
      apple_refresh_tokens: { "app.hauptgang.web" => "web-delete-refresh-token" }
    )

    assert_difference "User.count", -1 do
      assert_difference "PendingAppleRevocation.count", 1 do
        assert_enqueued_with(job: RevokeAppleTokensJob) do
          delete account_path, params: { confirmation: "DELETE" }
        end
      end
    end

    assert_redirected_to new_session_path
    revocation = PendingAppleRevocation.order(:id).last
    assert_equal "web-delete-refresh-token", revocation.refresh_token
    assert_equal "app.hauptgang.web", revocation.client_id

    get recipes_path
    assert_redirected_to new_session_path
  end

  test "deleting an owner hands the shared cookbook to the remaining member" do
    shared = create_shared_cookbook_for(@user)
    join_cookbook(shared, users(:two))

    delete account_path, params: { confirmation: "DELETE" }

    assert Cookbook.exists?(shared.id)
    assert_equal users(:two), shared.reload.owner
  end
end
