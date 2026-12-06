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

  test "shows the email and what deletion removes" do
    get account_path

    assert_response :success
    assert_match @user.email_address, response.body
    assert_select "[data-testid=delete-confirmation]"
  end

  test "deletion needs the confirmation phrase" do
    assert_no_difference "User.count" do
      delete account_path, params: { confirmation: "delete" }
    end

    assert_equal "Type DELETE to confirm.", flash[:alert]
    assert_redirected_to account_path
  end

  test "deletion with the phrase removes the account, signs out, and queues durable Apple token revocation" do
    user_id = @user.id
    Identity.create!(
      user: @user,
      provider: "apple",
      uid: "web-delete-apple-uid",
      email: @user.email_address,
      apple_refresh_tokens: { "app.hauptgang.web" => "web-delete-refresh-token" }
    )
    events = []
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |refresh_token:, client_id:|
      events << [ :revoked, User.exists?(user_id), { refresh_token:, client_id: } ]
      true
    end

    assert_difference "User.count", -1 do
      assert_difference "PendingAppleRevocation.count", 1 do
        assert_enqueued_with(job: RevokeAppleTokensJob) do
          delete account_path, params: { confirmation: "DELETE" }
        end
      end
    end

    assert_redirected_to new_session_path

    Oauth::AppleClient.stub(:new, fake_client) do
      perform_enqueued_jobs only: RevokeAppleTokensJob
    end

    assert_equal [
      [ :revoked, false, { refresh_token: "web-delete-refresh-token", client_id: "app.hauptgang.web" } ]
    ], events
    assert_equal 0, PendingAppleRevocation.count

    get recipes_path
    assert_redirected_to new_session_path
  end

  test "failed deletion does not record pending Apple revocations or terminate the session" do
    Identity.create!(
      user: @user,
      provider: "apple",
      uid: "web-failed-delete-apple-uid",
      email: @user.email_address,
      apple_refresh_tokens: { "app.hauptgang.web" => "must-not-revoke-token" }
    )

    assert_no_difference "PendingAppleRevocation.count" do
      assert_no_enqueued_jobs only: RevokeAppleTokensJob do
        with_failing_user_destroy do
          assert_raises(ActiveRecord::RecordNotDestroyed) do
            delete account_path, params: { confirmation: "DELETE" }
          end
        end
      end
    end

    assert User.exists?(@user.id)

    get account_path
    assert_response :success
  end

  test "deleting an owner hands the shared cookbook to the remaining member" do
    shared = create_shared_cookbook_for(@user)
    join_cookbook(shared, users(:two))

    delete account_path, params: { confirmation: "DELETE" }

    assert Cookbook.exists?(shared.id)
    assert_equal users(:two), shared.reload.owner
  end

  private
    def with_failing_user_destroy
      original = User.instance_method(:destroy!)
      User.define_method(:destroy!) { raise ActiveRecord::RecordNotDestroyed.new("boom", self) }
      yield
    ensure
      User.define_method(:destroy!, original)
    end
end
