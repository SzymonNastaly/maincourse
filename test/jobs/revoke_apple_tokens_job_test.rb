require "test_helper"

class RevokeAppleTokensJobTest < ActiveJob::TestCase
  test "revokes pending tokens and deletes them on success" do
    record = PendingAppleRevocation.create!(
      refresh_token: "token-to-revoke",
      client_id: "app.hauptgang.ios"
    )
    revoked = []
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |refresh_token:, client_id:|
      revoked << { refresh_token:, client_id: }
      true
    end

    Oauth::AppleClient.stub(:new, fake_client) do
      RevokeAppleTokensJob.perform_now
    end

    assert_equal [ { refresh_token: "token-to-revoke", client_id: "app.hauptgang.ios" } ], revoked
    assert_not PendingAppleRevocation.exists?(record.id)
  end

  test "increments attempts and records error category without raw message on transient failure" do
    record = PendingAppleRevocation.create!(
      refresh_token: "retry-token",
      client_id: "app.hauptgang.ios"
    )
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |**|
      raise Oauth::UnavailableError, "Apple outage with sensitive detail"
    end

    Rails.error.stub(:report, nil) do
      Oauth::AppleClient.stub(:new, fake_client) do
        RevokeAppleTokensJob.perform_now
      end
    end

    record.reload
    assert_equal 1, record.attempts
    assert_equal "Oauth::UnavailableError", record.last_error
  end

  test "unreadable encrypted row increments attempts via update_columns without blocking healthy rows" do
    bad = PendingAppleRevocation.create!(
      refresh_token: "will-be-corrupted",
      client_id: "app.hauptgang.ios"
    )
    raw = ActiveRecord::Base.connection.select_value(
      "SELECT refresh_token FROM pending_apple_revocations WHERE id = #{bad.id}"
    )
    parsed = JSON.parse(raw)
    parsed["p"][0] = parsed["p"][0] == "A" ? "B" : "A"
    ActiveRecord::Base.connection.exec_update(
      "UPDATE pending_apple_revocations SET refresh_token = ? WHERE id = ?",
      "SQL",
      [ parsed.to_json, bad.id ]
    )

    healthy = PendingAppleRevocation.create!(
      refresh_token: "healthy-token",
      client_id: "app.hauptgang.ios"
    )
    revoked = []
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |refresh_token:, client_id:|
      revoked << { refresh_token:, client_id: }
      true
    end

    Rails.error.stub(:report, nil) do
      Oauth::AppleClient.stub(:new, fake_client) do
        RevokeAppleTokensJob.perform_now
      end
    end

    assert_equal [ { refresh_token: "healthy-token", client_id: "app.hauptgang.ios" } ], revoked
    assert_not PendingAppleRevocation.exists?(healthy.id)
    assert_equal 1, PendingAppleRevocation.where(id: bad.id).pick(:attempts)
  end

  test "deletes record after reaching MAX_ATTEMPTS" do
    record = PendingAppleRevocation.create!(
      refresh_token: "exhausted-token",
      client_id: "app.hauptgang.ios",
      attempts: RevokeAppleTokensJob::MAX_ATTEMPTS - 1
    )
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |**|
      raise Oauth::UnavailableError, "still failing"
    end

    Rails.error.stub(:report, nil) do
      Oauth::AppleClient.stub(:new, fake_client) do
        RevokeAppleTokensJob.perform_now
      end
    end

    assert_not PendingAppleRevocation.exists?(record.id)
  end

  test "deletes records older than MAX_AGE without calling Apple" do
    record = PendingAppleRevocation.create!(
      refresh_token: "stale-token",
      client_id: "app.hauptgang.ios",
      created_at: (RevokeAppleTokensJob::MAX_AGE + 1.hour).ago
    )
    called = false
    fake_client = Object.new
    fake_client.define_singleton_method(:revoke!) do |**|
      called = true
      true
    end

    Oauth::AppleClient.stub(:new, fake_client) do
      RevokeAppleTokensJob.perform_now
    end

    assert_not called
    assert_not PendingAppleRevocation.exists?(record.id)
  end
end
