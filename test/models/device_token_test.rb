require "test_helper"

class DeviceTokenTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
  end

  test "register! updates an existing token (re-registration)" do
    DeviceToken.register!(user: @user, token: "abc123", environment: "sandbox")
    other = users(:two)
    record = DeviceToken.register!(user: other, token: "abc123", environment: "production")

    assert_equal 1, DeviceToken.where(token: "abc123").count
    assert_equal other, record.user
    assert_equal "production", record.environment
  end

  test "the same opaque token can exist for different providers" do
    apns = DeviceToken.register!(user: @user, token: "shared-value", provider: "apns", environment: "production")
    fcm = DeviceToken.register!(user: @user, token: "shared-value", provider: "fcm", environment: "production")

    assert_not_equal apns.id, fcm.id
    assert_equal 2, DeviceToken.where(token: "shared-value").count
  end

  test "register! normalizes supported languages, falls back to English, and resets when omitted" do
    record = DeviceToken.register!(user: @user, token: "lang", environment: "production", language: "pl-PL")
    assert_equal "pl", record.language
    assert_equal :pl, record.locale

    [ "fr", "", nil, "xx-invalid" ].each do |language|
      record = DeviceToken.register!(user: @user, token: "lang", environment: "production", language: language)
      assert_nil record.language, language.inspect
      assert_equal :en, record.locale
    end

    DeviceToken.register!(user: @user, token: "lang", environment: "production", language: "de")
    record = DeviceToken.register!(user: @user, token: "lang", environment: "production")
    assert_nil record.language
  end

  test "register! prunes oldest tokens beyond MAX_TOKENS_PER_USER" do
    base = Time.current - 30.days
    tokens = (1..(DeviceToken::MAX_TOKENS_PER_USER + 3)).map do |i|
      record = DeviceToken.register!(user: @user, token: "token-#{i}", environment: "production")
      record.update_column(:last_used_at, base + i.hours)
      record
    end

    newest = DeviceToken.register!(user: @user, token: "token-newest", environment: "production")

    remaining = @user.device_tokens.reload.pluck(:token)
    assert_equal DeviceToken::MAX_TOKENS_PER_USER, remaining.size
    assert_includes remaining, newest.token
    assert_not_includes remaining, tokens.first.token
  end
end
