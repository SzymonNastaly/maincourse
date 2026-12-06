require "test_helper"

class Api::V1::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  test "update changes the user's name" do
    patch api_v1_account_url,
      params: { user: { name: "New Name" } },
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert_equal "New Name", @user.reload.name
  end

  test "update toggles lifecycle notifications off" do
    patch api_v1_account_url,
          params: { user: { lifecycle_notifications_enabled: false } },
          headers: @auth_headers, as: :json

    assert_response :success
    assert_not @user.reload.lifecycle_notifications_enabled
    assert_equal false, response.parsed_body["user"]["lifecycle_notifications_enabled"]
  end

  test "update changes the communication language" do
    patch api_v1_account_url, params: { user: { communication_language: "de" } },
          headers: @auth_headers, as: :json

    assert_response :success
    assert_equal "de", @user.reload.communication_language
    assert_equal "de", response.parsed_body.dig("user", "communication_language")
  end

  test "update rejects an unsupported communication language" do
    patch api_v1_account_url, params: { user: { communication_language: "fr" } },
          headers: @auth_headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "invalid_request", response.parsed_body["error_code"]
    assert_equal "en", @user.reload.communication_language
  end

  test "update leaves the preference alone when not supplied" do
    @user.update_column(:lifecycle_notifications_enabled, false)

    patch api_v1_account_url, params: { user: { name: "Renamed" } },
          headers: @auth_headers, as: :json

    assert_response :success
    assert_not @user.reload.lifecycle_notifications_enabled
  end

  test "destroy deletes the account, cascades data, and queues durable Apple token revocation" do
    user_id = @user.id
    personal_cookbook_id = @user.personal_cookbook.id
    Identity.create!(
      user: @user,
      provider: "apple",
      uid: "api-delete-apple-uid",
      email: @user.email_address,
      apple_refresh_tokens: { "app.hauptgang.ios" => "ios-delete-refresh-token" }
    )
    events = []
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |refresh_token:, client_id:|
      events << [ :revoked, User.exists?(user_id), { refresh_token:, client_id: } ]
      true
    end

    assert_difference "PendingAppleRevocation.count", 1 do
      assert_enqueued_with(job: RevokeAppleTokensJob) do
        delete api_v1_account_url, headers: @auth_headers, as: :json
      end
    end

    assert_response :no_content
    assert_nil User.find_by(id: user_id)
    assert_nil Cookbook.find_by(id: personal_cookbook_id)

    Oauth::AppleClient.stub(:new, fake_client) do
      perform_enqueued_jobs only: RevokeAppleTokensJob
    end

    assert_equal [
      [ :revoked, false, { refresh_token: "ios-delete-refresh-token", client_id: "app.hauptgang.ios" } ]
    ], events
    assert_equal 0, PendingAppleRevocation.count
  end

  test "failed destroy does not record pending Apple revocations" do
    Identity.create!(
      user: @user,
      provider: "apple",
      uid: "api-failed-delete-apple-uid",
      email: @user.email_address,
      apple_refresh_tokens: { "app.hauptgang.ios" => "must-not-revoke-api-token" }
    )

    assert_no_difference "PendingAppleRevocation.count" do
      assert_no_enqueued_jobs only: RevokeAppleTokensJob do
        with_failing_user_destroy do
          assert_raises(ActiveRecord::RecordNotDestroyed) do
            delete api_v1_account_url, headers: @auth_headers, as: :json
          end
        end
      end
    end

    assert User.exists?(@user.id)
  end

  test "destroy revokes the api token" do
    delete api_v1_account_url, headers: @auth_headers, as: :json

    assert_response :no_content

    get api_v1_recipes_url, headers: @auth_headers, as: :json
    assert_response :unauthorized
  end

  test "destroy requires authentication" do
    delete api_v1_account_url, as: :json
    assert_response :unauthorized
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
