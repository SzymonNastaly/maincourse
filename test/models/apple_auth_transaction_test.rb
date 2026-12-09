require "test_helper"

class AppleAuthTransactionTest < ActiveSupport::TestCase
  RFC_7636_VERIFIER = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
  RFC_7636_CHALLENGE = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"

  test "start creates a five-minute transaction and returns a 32-byte opaque handle" do
    freeze_time do
      transaction, handle = AppleAuthTransaction.start!(
        code_challenge: RFC_7636_CHALLENGE,
        callback: "release"
      )

      assert_equal 43, handle.length
      assert_match(/\A[A-Za-z0-9_-]+\z/, handle)
      assert_equal Digest::SHA256.hexdigest(handle), transaction.handle_digest
      assert_equal "https://app.getmaincourse.com/android/auth/apple", transaction.return_uri
      assert_equal 5.minutes.from_now, transaction.expires_at
      refute_includes transaction.attributes.values, handle
      refute_includes AppleAuthTransaction.column_names, "code_verifier"
      refute_includes AppleAuthTransaction.column_names, "exchange_code"
    end
  end

  test "start validates PKCE challenge format and callback allowlist with local-only debug" do
    [ nil, 123, "a" * 42, "a" * 44, "a" * 42 + "=", "a" * 42 + "." ].each do |challenge|
      assert_raises(AppleAuthTransaction::InvalidStartError) do
        AppleAuthTransaction.start!(code_challenge: challenge, callback: "release")
      end
    end

    [ nil, 1, "", "https://attacker.example/callback", "DEBUG" ].each do |callback|
      assert_raises(AppleAuthTransaction::InvalidStartError) do
        AppleAuthTransaction.start!(code_challenge: RFC_7636_CHALLENGE, callback: callback)
      end
    end

    transaction, = AppleAuthTransaction.start!(code_challenge: RFC_7636_CHALLENGE, callback: "debug")
    assert_equal "com.getmaincourse.app.debug:/oauth/apple", transaction.return_uri

    Rails.env.stub(:local?, false) do
      assert_raises(AppleAuthTransaction::InvalidStartError) do
        AppleAuthTransaction.start!(code_challenge: RFC_7636_CHALLENGE, callback: "debug")
      end
    end
  end

  test "authorize stores exchange digest, caps expiry, and rejects expired or re-authorized transactions" do
    freeze_time do
      transaction = create_transaction(expires_at: 5.minutes.from_now)
      exchange_code = transaction.authorize!(user: users(:one))

      assert_equal 43, exchange_code.length
      assert_equal Digest::SHA256.hexdigest(exchange_code), transaction.exchange_digest
      assert_equal 1.minute.from_now, transaction.exchange_expires_at
      refute_includes transaction.attributes.values, exchange_code
      assert_raises(AppleAuthTransaction::AuthorizationStateError) { transaction.authorize!(user: users(:one)) }

      short = create_transaction(expires_at: 30.seconds.from_now)
      short.authorize!(user: users(:one))
      assert_equal 30.seconds.from_now, short.exchange_expires_at

      expired = create_transaction(expires_at: 1.second.ago)
      assert_raises(AppleAuthTransaction::AuthorizationStateError) { expired.authorize!(user: users(:one)) }
    end
  end

  test "exchange validates the RFC 7636 S256 vector and returns a normal session payload" do
    transaction = create_transaction(code_challenge: RFC_7636_CHALLENGE)
    exchange_code = transaction.authorize!(user: users(:one))

    payload = transaction.exchange!(
      exchange_code: exchange_code,
      code_verifier: RFC_7636_VERIFIER,
      device_name: "Pixel 10",
      onboarding_device_id: nil
    )

    token = ApiToken.find_by_raw_token(payload[:token])
    assert_equal users(:one), token.user
    assert_equal "Pixel 10", token.name
    assert_equal token.expires_at, payload[:expires_at]
    assert_equal users(:one).id, payload.dig(:user, :id)
    assert_equal users(:one).email_address, payload.dig(:user, :email)
    assert_predicate transaction.reload.consumed_at, :present?
  end

  test "wrong code and wrong verifier are generic failures that do not consume or mint tokens" do
    transaction = create_transaction(code_challenge: RFC_7636_CHALLENGE)
    exchange_code = transaction.authorize!(user: users(:one))

    assert_no_difference("ApiToken.count") do
      assert_raises(AppleAuthTransaction::ExchangeError) do
        transaction.exchange!(exchange_code: "x" * 43, code_verifier: RFC_7636_VERIFIER,
          device_name: nil, onboarding_device_id: nil)
      end
    end
    assert_nil transaction.reload.consumed_at

    assert_no_difference("ApiToken.count") do
      assert_raises(AppleAuthTransaction::ExchangeError) do
        transaction.exchange!(exchange_code: exchange_code, code_verifier: "A" * 43,
          device_name: nil, onboarding_device_id: nil)
      end
    end
    assert_nil transaction.reload.consumed_at
  end

  test "exchange rejects expired authorization and replay without another token" do
    transaction = create_transaction(code_challenge: RFC_7636_CHALLENGE)
    exchange_code = transaction.authorize!(user: users(:one))

    travel 61.seconds do
      assert_no_difference("ApiToken.count") do
        assert_raises(AppleAuthTransaction::ExchangeError) do
          transaction.exchange!(exchange_code: exchange_code, code_verifier: RFC_7636_VERIFIER,
            device_name: nil, onboarding_device_id: nil)
        end
      end
    end

    fresh = create_transaction(code_challenge: RFC_7636_CHALLENGE)
    fresh_code = fresh.authorize!(user: users(:one))
    fresh.exchange!(exchange_code: fresh_code, code_verifier: RFC_7636_VERIFIER,
      device_name: nil, onboarding_device_id: nil)

    assert_no_difference("ApiToken.count") do
      assert_raises(AppleAuthTransaction::ExchangeError) do
        fresh.exchange!(exchange_code: fresh_code, code_verifier: RFC_7636_VERIFIER,
          device_name: nil, onboarding_device_id: nil)
      end
    end
  end

  test "failed onboarding link rolls back token generation and consumption" do
    transaction = create_transaction(code_challenge: RFC_7636_CHALLENGE)
    exchange_code = transaction.authorize!(user: users(:one))

    assert_no_difference("ApiToken.count") do
      OnboardingResponse.stub(:link_to_user!, ->(**) { raise ActiveRecord::RecordInvalid }) do
        assert_raises(ActiveRecord::RecordInvalid) do
          transaction.exchange!(exchange_code: exchange_code, code_verifier: RFC_7636_VERIFIER,
            device_name: nil, onboarding_device_id: "broken-link")
        end
      end
    end
    assert_nil transaction.reload.consumed_at
  end

  private
    def create_transaction(code_challenge: RFC_7636_CHALLENGE, expires_at: 5.minutes.from_now)
      AppleAuthTransaction.create!(
        handle_digest: Digest::SHA256.hexdigest(SecureRandom.urlsafe_base64(32, padding: false)),
        code_challenge: code_challenge,
        return_uri: "https://app.getmaincourse.com/android/auth/apple",
        expires_at: expires_at
      )
    end
end
