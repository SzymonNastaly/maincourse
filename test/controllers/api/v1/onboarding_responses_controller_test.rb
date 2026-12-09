require "test_helper"

class Api::V1::OnboardingResponsesControllerTest < ActionDispatch::IntegrationTest
  test "create stores answers for an anonymous device and drops unknown keys" do
    assert_difference "OnboardingResponse.count", 1 do
      post api_v1_onboarding_response_url, params: {
        device_id: "$RCAnonymousID:new-device",
        answers: { household_size: 3, save_today: %w[screenshots notes], evil: "value" }
      }, as: :json
    end

    assert_response :created
    record = OnboardingResponse.find_by!(device_id: "$RCAnonymousID:new-device")
    assert_nil record.user_id
    assert_equal 3, record.answers["household_size"]
    assert_equal %w[screenshots notes], record.answers["save_today"]
    assert_nil record.answers["evil"]
  end

  test "create merges into existing unclaimed record without echoing prior answers" do
    OnboardingResponse.create!(
      device_id: "$RCAnonymousID:merge-device",
      answers: { household_size: 2 }
    )

    assert_no_difference "OnboardingResponse.count" do
      post api_v1_onboarding_response_url, params: {
        device_id: "$RCAnonymousID:merge-device",
        answers: { diet: %w[vegetarian] }
      }, as: :json
    end

    assert_response :created
    assert_equal({ "diet" => %w[vegetarian] }, response.parsed_body["answers"])
    record = OnboardingResponse.find_by!(device_id: "$RCAnonymousID:merge-device")
    assert_equal 2, record.answers["household_size"]
    assert_equal %w[vegetarian], record.answers["diet"]
  end

  test "create rejects mutation and hides answers for a claimed device_id" do
    claimed = OnboardingResponse.create!(
      device_id: "$RCAnonymousID:claimed-device",
      answers: { household_size: 4, diet: %w[vegan] },
      user: users(:one)
    )

    post api_v1_onboarding_response_url, params: {
      device_id: "$RCAnonymousID:claimed-device",
      answers: { household_size: 1 }
    }, as: :json

    assert_response :conflict
    assert_equal "forbidden", response.parsed_body["error_code"]
    assert_nil response.parsed_body["answers"]
    assert_equal({ "household_size" => 4, "diet" => %w[vegan] }, claimed.reload.answers)
  end

  test "signup links existing anonymous response to the new user" do
    OnboardingResponse.create!(
      device_id: "$RCAnonymousID:signup-link",
      answers: { household_size: 5 }
    )

    post api_v1_registration_url, params: {
      email: "linker@example.com",
      password: "password1234",
      password_confirmation: "password1234",
      onboarding_device_id: "$RCAnonymousID:signup-link"
    }, as: :json

    assert_response :created
    user = User.find_by!(email_address: "linker@example.com")
    assert_equal user.id, OnboardingResponse.find_by(device_id: "$RCAnonymousID:signup-link").user_id
  end
end
