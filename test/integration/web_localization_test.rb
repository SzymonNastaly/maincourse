require "test_helper"

class WebLocalizationTest < ActionDispatch::IntegrationTest
  test "browser preferences negotiate supported base languages and restore the request locale" do
    {
      "de-CH,de;q=0.9,en;q=0.8" => "de",
      "fr,pl-PL;q=0.8,de;q=0.5" => "pl",
      "de;q=0,pl;q=0.5" => "pl",
      "../../de" => "en"
    }.each do |header, language|
      get new_session_path, headers: { "Accept-Language" => header }
      assert_response :success
      assert_select "html[lang='#{language}']"
      assert_equal language, response.headers["Content-Language"]
      assert_equal :en, I18n.locale
    end
  end

  test "explicit language persists through sign in, preserves deep links, and can return to browser defaults" do
    deep_link = edit_password_path(users(:one).password_reset_token)
    patch locale_path, params: { locale: "pl", return_to: deep_link }
    assert_redirected_to deep_link

    post session_path, params: { email_address: users(:one).email_address, password: "password" }
    get recipes_path, headers: { "Accept-Language" => "de" }
    assert_select "html[lang=pl]"
    assert_select "h1", text: "Wszystkie przepisy"

    patch locale_path, params: { locale: "auto" }, headers: { "Referer" => edit_settings_url }
    get edit_settings_path, headers: { "Accept-Language" => "de" }
    assert_select "html[lang=de]"
    assert_select "h1", text: "Einstellungen"
  end

  test "unsupported preferences and external redirect targets are ignored" do
    cookies[:web_locale] = "unsupported"
    get new_session_path, headers: { "Accept-Language" => "pl" }
    assert_select "html[lang=pl]"

    [ "fr", "../../pl", [ "pl" ], { language: "pl" } ].each do |invalid|
      patch locale_path, params: { locale: invalid, return_to: "https://other.example/sign_in" }, headers: { "Referer" => "https://other.example/sign_in" }
      assert_redirected_to root_path
      assert_equal "unsupported", cookies[:web_locale]
    end
  end

  test "web sign-up starts the email language from the page language and later browsers do not change it" do
    post registration_path, headers: { "Accept-Language" => "de" }, params: {
      user: { name: "Lea", email_address: "lea@example.com", password: "password1234", password_confirmation: "password1234" }
    }
    user = User.find_by!(email_address: "lea@example.com")
    assert_equal "de", user.communication_language

    sign_out
    assert_enqueued_email_with PasswordsMailer, :reset, args: [ user ] do
      post passwords_path, headers: { "Accept-Language" => "pl" }, params: { email_address: user.email_address }
    end
    assert_equal "Passwort zurücksetzen", PasswordsMailer.reset(user).message.subject
  end

  test "translated interpolation escapes user data, failed imports use codes, and API errors stay English" do
    sign_in_as users(:one)
    cookbook = users(:one).personal_cookbook
    cookbook.update!(name: '<script>alert("cookbook")</script>')
    cookbook.recipes.create!(name: "Importing…", user: users(:one), import_status: :failed,
      import_error_code: "no_recipe_in_photo", error_message: "Legacy English failure")

    get recipes_path, headers: { "Accept-Language" => "pl" }
    assert_select "script", text: /alert\("cookbook"\)/, count: 0
    assert_includes response.body, "&lt;script&gt;"
    assert_select "[data-testid=failed-import]", text: /Na tym zdjęciu nie ma przepisu/
    assert_not_includes response.body, "Legacy English failure"

    post api_v1_session_path, params: { email_address: "nobody@example.com", password: "wrong" }, as: :json,
      headers: { "Accept-Language" => "pl" }
    assert_response :unauthorized
    assert_equal "invalid_credentials", response.parsed_body["error_code"]
    assert_equal :en, I18n.locale
  end
end
