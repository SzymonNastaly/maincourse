require "test_helper"

class Api::V1::DeviceTokensControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    _record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
  end

  test "create registers a token" do
    post api_v1_device_tokens_url,
         params: { token: "abcdef", environment: "sandbox", time_zone: "Europe/Zurich", language: "de" },
         headers: @auth_headers, as: :json

    assert_response :created
    registration = @user.device_tokens.find_by!(token: "abcdef")
    assert_equal 1, @user.device_tokens.count
    assert_equal "sandbox", registration.environment
    assert_equal "apns", registration.provider
    assert_equal "de", registration.language
    assert_equal "de", response.parsed_body["language"]
    assert_equal "Europe/Zurich", @user.reload.time_zone
  end

  test "create ignores an unknown time zone" do
    @user.update_column(:time_zone, "Europe/Zurich")

    post api_v1_device_tokens_url,
         params: { token: "tz-token-2", environment: "sandbox", time_zone: "Mars/Olympus" },
         headers: @auth_headers, as: :json

    assert_response :created
    assert_equal "Europe/Zurich", @user.reload.time_zone
  end

  test "create rejects blank token" do
    post api_v1_device_tokens_url,
         params: { token: "", environment: "production" },
         headers: @auth_headers, as: :json

    assert_response :unprocessable_entity
    assert_equal "invalid_request", response.parsed_body["error_code"]
  end

  test "destroy removes the user's token" do
    DeviceToken.register!(user: @user, token: "to-delete", environment: "production")

    delete api_v1_device_token_url(token: "to-delete"), headers: @auth_headers, as: :json

    assert_response :no_content
    assert_nil DeviceToken.find_by(token: "to-delete")
  end
end
