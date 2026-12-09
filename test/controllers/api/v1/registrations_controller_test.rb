require "test_helper"

class Api::V1::RegistrationsControllerTest < ActionDispatch::IntegrationTest
  test "create returns token with valid params" do
    assert_difference "User.count", 1 do
      post api_v1_registration_url, params: {
        name: "New",
        email: "new-user@example.com",
        password: "password1234",
        password_confirmation: "password1234",
        device_name: "iPhone 15"
      }, as: :json
    end

    assert_response :created
    json = response.parsed_body
    assert_not_nil json["token"]
    assert_not_nil json["expires_at"]
    assert_not_nil json["user"]["id"]
    assert_equal "new-user@example.com", json["user"]["email"]
    assert_equal true, json.dig("user", "lifecycle_notifications_enabled")
    assert_equal "en", json.dig("user", "communication_language")

    user = User.find_by!(email_address: "new-user@example.com")
    assert_equal "iPhone 15", user.api_tokens.last.name
  end

  test "create returns 422 when password is shorter than 12 characters" do
    assert_no_difference "User.count" do
      post api_v1_registration_url, params: {
        email: "short-password@example.com",
        password: "short-pass1",
        password_confirmation: "short-pass1"
      }, as: :json
    end

    assert_response :unprocessable_entity
    json = response.parsed_body
    assert_equal "validation_failed", json["error_code"]
    assert_includes json["error_details"], {
      "field" => "password",
      "code" => "too_short",
      "params" => { "count" => 12 }
    }
  end
end
