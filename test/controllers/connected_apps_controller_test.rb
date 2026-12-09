require "test_helper"

class ConnectedAppsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
  end

  test "disconnecting ends the app's access and its refresh token" do
    client = create_oauth_client
    sign_in_as @user
    exchange_code client, approve_authorization(client)
    tokens = response.parsed_body

    delete connected_app_path(client.id)

    assert_redirected_to edit_settings_path
    assert_equal "The app is disconnected and can no longer reach your account.", flash[:notice]
    mcp_request(tokens.fetch("access_token"), "tools/list")
    assert_response :unauthorized
    refresh_tokens client, tokens.fetch("refresh_token")
    assert_equal "invalid_grant", response.parsed_body.fetch("error")
  end

  test "a user cannot disconnect another user's app" do
    client = create_oauth_client
    token = mcp_token_for(users(:two), client:)
    sign_in_as @user

    delete connected_app_path(client.id)

    mcp_request(token, "tools/list")
    assert_response :success
  end
end
