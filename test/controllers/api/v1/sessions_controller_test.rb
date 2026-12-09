require "test_helper"

class Api::V1::SessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
  end

  test "create returns token with valid credentials" do
    @user.update!(lifecycle_notifications_enabled: false)

    post api_v1_session_url, params: {
      email: @user.email_address,
      password: "password",
      device_name: "iPhone 15"
    }, as: :json

    assert_response :created
    json = response.parsed_body
    assert_not_nil json["token"]
    assert_not_nil json["expires_at"]
    assert_equal @user.id, json["user"]["id"]
    assert_equal @user.email_address, json["user"]["email"]
    assert_equal false, json.dig("user", "lifecycle_notifications_enabled")
    assert_equal "iPhone 15", @user.api_tokens.last.name
  end

  test "create returns 401 with invalid password" do
    post api_v1_session_url, params: {
      email: @user.email_address,
      password: "wrong_password"
    }, as: :json

    assert_response :unauthorized
    assert_equal "Invalid email or password", response.parsed_body["error"]
  end

  test "token is invalid after logout" do
    _token_record, raw_token = ApiToken.generate_for(@user)

    delete api_v1_session_url,
      headers: { "Authorization" => "Bearer #{raw_token}" },
      as: :json

    assert_response :ok
    assert_equal "Logged out successfully", response.parsed_body["message"]

    get api_v1_recipes_url,
      headers: { "Authorization" => "Bearer #{raw_token}" },
      as: :json

    assert_response :unauthorized
  end
end
