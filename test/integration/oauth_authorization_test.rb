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

  test "a signed-out authorize request returns to the same URL after Google sign-in" do
    Identity.create!(provider: "google", uid: "google-connector-user", email: @user.email_address, user: @user)
    authorize_url = oauth_authorization_url(authorize_params(@client))

    get authorize_url
    assert_redirected_to new_session_url

    with_google_sign_in(uid: "google-connector-user", email: @user.email_address) do
      get auth_google_oauth2_callback_path
    end
    assert_redirected_to authorize_url

    follow_redirect!
    assert_response :success
    assert_select "[data-testid=oauth-heading]", "Claude wants to access your MainCourse account"
  end

  test "the consent screen names the client, the redirect host, the account and the permission" do
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(@client)

    assert_response :success
    assert_select "[data-testid=oauth-heading]", "Claude wants to access your MainCourse account"
    assert_select "[data-testid=oauth-redirect-host]", "claude.ai"
    assert_select "li", "read, save and change your recipes, and add items to your shopping lists"
    assert_includes response.body, "Signed in as one@example.com"
    assert_select "form[action='/oauth/authorize'][data-turbo='false']", 2
    assert_select "form[action='/oauth/authorize'] input[name=_method][value=delete]", 1
    assert_includes response.headers["Content-Security-Policy"], "frame-ancestors 'none'"
    assert_not_includes response.headers["Content-Security-Policy"], "form-action"
  end

  test "the consent screen follows the browser language and keeps the request across a language switch" do
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(@client), headers: { "Accept-Language" => "de" }

    assert_select "[data-testid=oauth-heading]", "Claude möchte auf dein MainCourse-Konto zugreifen"
    assert_select "input[type=submit][value=Erlauben]"
    return_to = css_select("input[name=return_to]").first["value"]
    assert_equal "/oauth/authorize", URI(return_to).path
    assert_equal authorize_params(@client).transform_keys(&:to_s), Rack::Utils.parse_query(URI(return_to).query)
  end

  test "the consent screen escapes a client name that carries markup" do
    client = create_oauth_client(name: "<b>Claude</b>")
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(client)

    assert_select "[data-testid=oauth-heading] b", 0
    assert_select "[data-testid=oauth-heading]", "<b>Claude</b> wants to access your MainCourse account"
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

  test "the token endpoint accepts a form-encoded body" do
    sign_in_as @user
    body = URI.encode_www_form(
      grant_type: "authorization_code", client_id: @client.uid, redirect_uri: @client.redirect_uri,
      code: approve_authorization(@client), code_verifier: OauthFlowTestHelper::CODE_VERIFIER
    )

    post oauth_token_path, params: body, headers: { "Content-Type" => "application/x-www-form-urlencoded" }

    assert_response :success
    assert_equal "recipes", response.parsed_body["scope"]
    assert_equal 1, Doorkeeper::AccessToken.count
  end

  test "a wrong PKCE verifier is refused" do
    sign_in_as @user
    code = approve_authorization(@client)

    exchange_code @client, code, code_verifier: "not-the-verifier-that-made-the-challenge-0000000"

    assert_response :bad_request
    assert_equal "invalid_grant", response.parsed_body["error"]
    assert_equal 0, Doorkeeper::AccessToken.count
  end

  test "an authorize request without a PKCE challenge is sent back with invalid_request" do
    sign_in_as @user

    get oauth_authorization_path, params: authorize_params(@client).except(:code_challenge, :code_challenge_method)

    assert_equal "claude.ai", URI(response.location).host
    assert_equal "invalid_request", redirect_query["error"]
    assert_equal "state-123", redirect_query["state"]
  end

  test "the plain PKCE method is refused" do
    sign_in_as @user

    get oauth_authorization_path,
      params: authorize_params(@client, code_challenge: OauthFlowTestHelper::CODE_VERIFIER, code_challenge_method: "plain")

    assert_equal "invalid_code_challenge_method", redirect_query["error"]
  end

  test "denying redirects to the client with access_denied" do
    sign_in_as @user

    assert_no_difference "Doorkeeper::AccessGrant.count" do
      delete oauth_authorization_path, params: authorize_params(@client)
    end

    callback = URI(response.location)
    assert_equal "https://claude.ai/api/mcp/auth_callback", "#{callback.scheme}://#{callback.host}#{callback.path}"
    assert_equal "access_denied", redirect_query["error"]
    assert_equal "state-123", redirect_query["state"]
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

  private
    def with_google_sign_in(uid:, email:)
      previous_mode = OmniAuth.config.test_mode
      previous_auth = OmniAuth.config.mock_auth[:google_oauth2]
      OmniAuth.config.test_mode = true
      OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
        provider: "google_oauth2", uid:, info: { email:, email_verified: true }, credentials: { token: "provider-token" }
      )
      yield
    ensure
      OmniAuth.config.test_mode = previous_mode
      OmniAuth.config.mock_auth[:google_oauth2] = previous_auth
    end

    # The test environment turns CSRF protection off.
    def with_forgery_protection
      previous = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      yield
    ensure
      ActionController::Base.allow_forgery_protection = previous
    end
end
