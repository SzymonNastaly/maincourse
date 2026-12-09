require "test_helper"

class OauthAuthorizationTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @client = create_oauth_client
  end

  test "a signed-out authorize request returns to the same URL after password sign-in" do
    # The URL rides in the 4 KB cookie session, so a long `state` must survive.
    authorize_url = oauth_authorization_url(authorize_params(@client, state: "s" * 1024))

    get authorize_url
    assert_redirected_to new_session_url

    post session_path, params: { email_address: @user.email_address, password: "password" }
    assert_redirected_to authorize_url

    follow_redirect!
    assert_response :success
    assert_select "[data-testid=oauth-heading]", "Claude wants to access your MainCourse account"
    assert_select "input[name=state][value=?]", "s" * 1024, count: 2
  end

  test "allowing issues a code that the PKCE verifier exchanges for hashed tokens" do
    sign_in_as @user
    freeze_time

    post oauth_authorization_path, params: authorize_params(@client)

    callback = URI(response.location)
    assert_equal "https://claude.ai/api/mcp/auth_callback", "#{callback.scheme}://#{callback.host}#{callback.path}"
    assert_equal "state-123", redirect_query["state"]
    code = redirect_query.fetch("code")

    sign_out
    exchange_code @client, code

    assert_response :success
    body = response.parsed_body
    assert_equal "Bearer", body["token_type"]
    assert_equal 3600, body["expires_in"]
    assert_equal "recipes", body["scope"]
    assert_equal "no-store", response.headers["Cache-Control"]
    token = Doorkeeper::AccessToken.find_by!(resource_owner_id: @user.id)
    assert_equal Digest::SHA256.hexdigest(body["access_token"]), token.token
    assert_equal Digest::SHA256.hexdigest(body["refresh_token"]), token.refresh_token

    exchange_code @client, code
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body["error"]
  end

  test "PKCE is enforced on authorize and token exchange" do
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(@client).except(:code_challenge, :code_challenge_method)
    assert_equal "claude.ai", URI(response.location).host
    assert_equal "invalid_request", redirect_query["error"]
    assert_equal "state-123", redirect_query["state"]

    get oauth_authorization_path,
      params: authorize_params(@client, code_challenge: OauthFlowTestHelper::CODE_VERIFIER, code_challenge_method: "plain")
    assert_equal "invalid_code_challenge_method", redirect_query["error"]

    code = approve_authorization(@client)
    exchange_code @client, code, code_verifier: "not-the-verifier-that-made-the-challenge-0000000"
    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body["error"]
    assert_equal 0, Doorkeeper::AccessToken.count
  end

  test "Allow needs the CSRF token from the consent screen" do
    sign_in_as @user

    with_forgery_protection do
      assert_no_difference "Doorkeeper::AccessGrant.count" do
        post oauth_authorization_path, params: authorize_params(@client)
      end
      assert_response :unprocessable_entity

      get oauth_authorization_path, params: authorize_params(@client)
      token = css_select("form[action='/oauth/authorize'] input[name=authenticity_token]").first["value"]
      assert_difference "Doorkeeper::AccessGrant.count", 1 do
        post oauth_authorization_path, params: authorize_params(@client, authenticity_token: token)
      end
      assert_equal "state-123", redirect_query["state"]
    end
  end

  test "an unregistered redirect URI is shown an error instead of being redirected to" do
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(@client, redirect_uri: "https://evil.example/callback")

    assert_response :bad_request
    assert_select "h1", "This connection could not be started"
    assert_select "[data-testid=oauth-error]"
  end

  test "deleting the account deletes its codes and tokens" do
    sign_in_as @user
    exchange_code @client, approve_authorization(@client)
    approve_authorization(@client)
    assert_equal [ 2, 1 ], [ Doorkeeper::AccessGrant.count, Doorkeeper::AccessToken.count ]

    @user.destroy!

    assert_equal [ 0, 0 ], [ Doorkeeper::AccessGrant.count, Doorkeeper::AccessToken.count ]
  end

  test "another client cannot revoke a token it does not own" do
    sign_in_as @user
    exchange_code @client, approve_authorization(@client)
    tokens = response.parsed_body

    other_client = create_oauth_client(name: "Another client")
    post "/oauth/revoke", params: { token: tokens.fetch("refresh_token"), client_id: other_client.uid }

    assert_response :forbidden
    assert Doorkeeper::AccessToken.by_token(tokens.fetch("access_token")).accessible?
  end

  test "an OAuth access token is not accepted by the app API" do
    sign_in_as @user
    exchange_code @client, approve_authorization(@client)
    access_token = response.parsed_body.fetch("access_token")

    get "/api/v1/recipes", headers: { "Authorization" => "Bearer #{access_token}" }

    assert_response :unauthorized
    assert_equal "unauthorized", response.parsed_body["error_code"]
  end

  private
    # The test environment turns CSRF protection off.
    def with_forgery_protection
      previous = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      yield
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end
end
