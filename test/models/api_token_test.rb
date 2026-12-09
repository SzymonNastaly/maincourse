require "test_helper"

class ApiTokenTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
  end

  test "generate_for creates a token findable while active and excludes invalid, blank, revoked, and expired" do
    token_record, raw_token = ApiToken.generate_for(@user, name: "Test Device")

    assert token_record.persisted?
    assert_equal @user, token_record.user
    assert_equal "Test Device", token_record.name
    assert token_record.expires_at > Time.current
    assert raw_token.length > 20

    assert_equal token_record, ApiToken.find_by_raw_token(raw_token)
    assert_nil ApiToken.find_by_raw_token("invalid_token")
    assert_nil ApiToken.find_by_raw_token(nil)
    assert_nil ApiToken.find_by_raw_token("")
    assert_nil ApiToken.find_by_raw_token("test_token_revoked")
    assert_nil ApiToken.find_by_raw_token("test_token_expired")
  end

  test "touch_last_used! updates nil timestamp and throttles within window" do
    token_record, _raw = ApiToken.generate_for(@user)
    assert_nil token_record.last_used_at

    token_record.touch_last_used!
    assert_not_nil token_record.last_used_at

    token_record.update_column(:last_used_at, 1.minute.ago)
    original_time = token_record.last_used_at

    token_record.touch_last_used!
    assert_equal original_time, token_record.reload.last_used_at
  end
end
