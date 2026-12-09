require "test_helper"

class SettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    sign_in_as @user
  end

  test "updates allowed settings and ignores privileged attributes" do
    assert @user.lifecycle_notifications_enabled

    patch settings_path, params: {
      user: {
        name: "Szymon",
        communication_language: "pl",
        lifecycle_notifications_enabled: "0",
        pro: "true",
        admin: "true"
      }
    }

    assert_redirected_to edit_settings_path
    @user.reload
    assert_equal "Szymon", @user.name
    assert_equal "pl", @user.communication_language
    assert_not @user.lifecycle_notifications_enabled
    assert_not @user.pro
    assert_not @user.admin
  end

  test "rejects an unsupported email language" do
    patch settings_path, params: { user: { communication_language: "fr" } }

    assert_response :unprocessable_entity
    assert_equal "en", @user.reload.communication_language
  end
end
