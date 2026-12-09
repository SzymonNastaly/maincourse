require "test_helper"

class Api::V1::AccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  test "update changes allowed fields and preserves omitted preferences" do
    patch api_v1_account_url,
          params: { user: { name: "New Name", lifecycle_notifications_enabled: false, communication_language: "de" } },
          headers: @auth_headers, as: :json

    assert_response :success
    assert_equal "New Name", @user.reload.name
    assert_not @user.lifecycle_notifications_enabled
    assert_equal "de", @user.communication_language
    assert_equal false, response.parsed_body.dig("user", "lifecycle_notifications_enabled")
    assert_equal "de", response.parsed_body.dig("user", "communication_language")

    patch api_v1_account_url, params: { user: { name: "Renamed" } },
          headers: @auth_headers, as: :json

    assert_response :success
    assert_equal "Renamed", @user.reload.name
    assert_not @user.lifecycle_notifications_enabled
  end

  test "update rejects an unsupported communication language" do
    patch api_v1_account_url, params: { user: { communication_language: "fr" } },
          headers: @auth_headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "invalid_request", response.parsed_body["error_code"]
    assert_equal "en", @user.reload.communication_language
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

    assert_difference "PendingAppleRevocation.count", 1 do
      assert_enqueued_with(job: RevokeAppleTokensJob) do
        delete api_v1_account_url, headers: @auth_headers, as: :json
      end
    end

    assert_response :no_content
    assert_nil User.find_by(id: user_id)
    assert_nil Cookbook.find_by(id: personal_cookbook_id)

    get api_v1_recipes_url, headers: @auth_headers, as: :json
    assert_response :unauthorized
  end
end
