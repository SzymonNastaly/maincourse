require "test_helper"

class ConnectedAppsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
  end

  test "Settings shows how to connect Claude and each connected app" do
    claude = create_oauth_client(name: "Claude")
    mcp_token_for(@user, client: claude, created_at: 3.hours.ago)
    mcp_token_for(@user, client: claude, created_at: 2.days.ago)
    mcp_token_for(@user, client: create_oauth_client(name: "Disconnected"), revoked_at: 1.day.ago)
    mcp_token_for(users(:two), client: create_oauth_client(name: "Someone else's"))
    sign_in_as @user

    get edit_settings_path

    assert_response :success
    assert_select "[data-testid=mcp-url]", "https://app.getmaincourse.com/mcp"
    assert_select "[data-testid=connected-apps] ol li", 3
    assert_select "[data-testid=connected-app]", 1 do
      assert_select "span", text: "Claude"
      assert_select "span", text: "Returns to claude.ai · last active about 3 hours ago"
      assert_select "button[data-turbo-confirm=?]", "Disconnect Claude? It loses access to your account at once.", text: "Disconnect"
    end
  end

  test "Settings says so when no app is connected" do
    sign_in_as @user

    get edit_settings_path

    assert_select "[data-testid=connected-app]", 0
    assert_select "[data-testid=connected-apps] p", "No apps are connected."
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
    sign_in_as @user
    get edit_settings_path
    assert_select "[data-testid=connected-app]", 0
  end

  test "a user cannot disconnect another user's app" do
    client = create_oauth_client
    token = mcp_token_for(users(:two), client:)
    sign_in_as @user

    delete connected_app_path(client.id)

    mcp_request(token, "tools/list")
    assert_response :success
  end

  test "the section is translated" do
    mcp_token_for(@user, client: create_oauth_client(name: "Claude"))
    sign_in_as @user

    {
      "de" => [ "Verbundene Apps", "Trennen" ],
      "pl" => [ "Połączone aplikacje", "Odłącz" ]
    }.each do |locale, (title, disconnect)|
      get edit_settings_path, headers: { "Accept-Language" => locale }

      assert_select ".translation_missing", count: 0
      assert_select ".mc-section-label", text: title
      assert_select "[data-testid=disconnect-app]", disconnect
    end
  end
end
