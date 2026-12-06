require "test_helper"

class PendingAppleRevocationTest < ActiveSupport::TestCase
  test "encrypts refresh_token at rest" do
    raw_token = "secret-apple-refresh-token"
    record = PendingAppleRevocation.create!(
      refresh_token: raw_token,
      client_id: "app.hauptgang.ios"
    )

    ciphertext = PendingAppleRevocation.connection.select_value(
      "SELECT refresh_token FROM pending_apple_revocations WHERE id = #{record.id.to_i}"
    )

    assert_not_equal raw_token, ciphertext
    assert_not_includes ciphertext, raw_token
    assert_equal raw_token, record.reload.refresh_token
  end

  test "requires refresh_token and client_id" do
    record = PendingAppleRevocation.new

    assert_not record.valid?
    assert record.errors.of_kind?(:refresh_token, :blank)
    assert record.errors.of_kind?(:client_id, :blank)
  end
end
