require "test_helper"

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  test "new renders signup page" do
    get new_registration_path
    assert_response :success
  end

  test "create registers a user with a valid 12-character password and signs them in" do
    assert_difference [ "User.count", "Session.count" ], 1 do
      post registration_path, params: {
        user: {
          name: "New Chef",
          email_address: "new-web-user@example.com",
          password: "valid-password12",
          password_confirmation: "valid-password12"
        }
      }
    end

    assert_redirected_to root_path
    user = User.find_by!(email_address: "new-web-user@example.com")
    assert_equal "New Chef", user.name
    assert_not user.admin?
    assert_not user.pro?
  end

  test "create rejects passwords shorter than 12 characters" do
    assert_no_difference [ "User.count", "Session.count" ] do
      post registration_path, params: {
        user: {
          name: "Short Pass",
          email_address: "short-web-user@example.com",
          password: "too-short11",
          password_confirmation: "too-short11"
        }
      }
    end

    assert_response :unprocessable_entity
  end

  test "create ignores mass-assigned admin and pro attributes" do
    assert_difference "User.count", 1 do
      post registration_path, params: {
        user: {
          name: "Sneaky Chef",
          email_address: "mass-assign@example.com",
          password: "valid-password12",
          password_confirmation: "valid-password12",
          admin: true,
          pro: true
        }
      }
    end

    user = User.find_by!(email_address: "mass-assign@example.com")
    assert_not user.admin?
    assert_not user.pro?
  end

  test "create is rate limited to 10 attempts per 3 minutes" do
    memory_store = ActiveSupport::Cache::MemoryStore.new

    RegistrationsController.cache_store.stub(
      :increment,
      ->(*args, **kwargs) { memory_store.increment(*args, **kwargs) }
    ) do
      10.times do |i|
        post registration_path, params: {
          user: {
            email_address: "rate-limit-#{i}@example.com",
            password: "short",
            password_confirmation: "short"
          }
        }
        assert_response :unprocessable_entity
      end

      assert_no_difference "User.count" do
        post registration_path, params: {
          user: {
            email_address: "rate-limit-blocked@example.com",
            password: "valid-password12",
            password_confirmation: "valid-password12"
          }
        }
      end

      assert_redirected_to new_registration_path
      assert_equal I18n.t("web.flash.try_later"), flash[:alert]
    end
  end
end
