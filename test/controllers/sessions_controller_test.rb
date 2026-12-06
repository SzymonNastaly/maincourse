require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = User.take }

  test "new" do
    get new_session_path
    assert_response :success
  end

  test "new shows configured OAuth providers as POST forms" do
    oauth_config = Rails.application.config.x.oauth

    oauth_config.stub(:apple_enabled, true) do
      oauth_config.stub(:google_enabled, true) do
        get new_session_path
      end
    end

    assert_select "form[action='/auth/apple'][method='post']"
    assert_select "form[action='/auth/google_oauth2'][method='post']"
    assert_select "form[action^='/auth/'][data-turbo='false']", count: 2
  end

  test "new hides OAuth providers on the legacy production host" do
    host! "cook.hauptgang.app"
    oauth_config = Rails.application.config.x.oauth

    Rails.env.stub(:production?, true) do
      oauth_config.stub(:apple_enabled, true) do
        oauth_config.stub(:google_enabled, true) do
          get new_session_path
        end
      end
    end

    assert_response :success
    assert_select "form[action='/auth/apple']", count: 0
    assert_select "form[action='/auth/google_oauth2']", count: 0
  end

  test "create with valid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "password" }

    assert_redirected_to root_path
    assert cookies[:session_id]
  end

  test "create with invalid credentials" do
    post session_path, params: { email_address: @user.email_address, password: "wrong" }

    assert_redirected_to new_session_path
    assert_nil cookies[:session_id]
  end

  test "create rotates the Rails session, clears stale keys, and preserves return_to" do
    sign_in_as(users(:one))
    patch active_cookbook_path(cookbook_id: users(:one).personal_cookbook.id)
    assert_equal users(:one).personal_cookbook.id, session[:cookbook_id]

    # Simulate an expired auth cookie while the Rails session cookie still holds stale state.
    cookies.delete("session_id")
    get edit_settings_path
    assert_redirected_to new_session_path
    assert_equal users(:one).personal_cookbook.id, session[:cookbook_id]
    assert_equal edit_settings_url, session[:return_to_after_authenticating]

    previous_session_id = session.id.to_s
    assert_predicate previous_session_id, :present?

    post session_path, params: { email_address: users(:two).email_address, password: "password" }

    assert_redirected_to edit_settings_url
    assert_not_equal previous_session_id, session.id.to_s
    assert_nil session[:cookbook_id]
    assert_nil session[:return_to_after_authenticating]
  end

  test "destroy" do
    sign_in_as(User.take)

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
  end

  test "destroy rotates the Rails session and clears stale keys" do
    sign_in_as(users(:one))
    patch active_cookbook_path(cookbook_id: users(:one).personal_cookbook.id)
    assert_equal users(:one).personal_cookbook.id, session[:cookbook_id]

    previous_session_id = session.id.to_s
    assert_predicate previous_session_id, :present?

    delete session_path

    assert_redirected_to new_session_path
    assert_empty cookies[:session_id]
    assert_not_equal previous_session_id, session.id.to_s
    assert_nil session[:cookbook_id]
  end
end
