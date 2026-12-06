require "test_helper"

class Api::V1::Webhooks::RevenuecatControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @webhook_url = api_v1_webhooks_revenuecat_url
    @webhook_secret = "test-revenuecat-secret"
    @auth_headers = { "Authorization" => @webhook_secret }
    ENV["REVENUECAT_WEBHOOK_SECRET"] = @webhook_secret
  end

  teardown do
    ENV.delete("REVENUECAT_WEBHOOK_SECRET")
  end

  test "sets user pro when entitlement is active" do
    assert_not @user.pro?

    post @webhook_url, params: webhook_payload(
      app_user_id: @user.id,
      entitlement_active: true,
      expires_date: 1.month.from_now.iso8601
    ), headers: @auth_headers, as: :json

    assert_response :ok
    assert @user.reload.pro?
  end

  test "removes pro when entitlement is expired" do
    @user.update!(pro: true)

    post @webhook_url, params: webhook_payload(
      app_user_id: @user.id,
      entitlement_active: true,
      expires_date: 1.day.ago.iso8601
    ), headers: @auth_headers, as: :json

    assert_response :ok
    assert_not @user.reload.pro?
  end

  test "removes pro when entitlement is absent" do
    @user.update!(pro: true)

    post @webhook_url, params: webhook_payload(
      app_user_id: @user.id,
      entitlement_active: false
    ), headers: @auth_headers, as: :json

    assert_response :ok
    assert_not @user.reload.pro?
  end

  test "returns 200 for unknown user" do
    post @webhook_url, params: webhook_payload(
      app_user_id: 999999,
      entitlement_active: true,
      expires_date: 1.month.from_now.iso8601
    ), headers: @auth_headers, as: :json

    assert_response :ok
  end

  test "returns 401 with invalid authorization when secret is configured" do
    with_webhook_secret("correct-secret") do
      post @webhook_url,
        params: webhook_payload(app_user_id: @user.id, entitlement_active: true),
        headers: { "Authorization" => "wrong-secret" },
        as: :json

      assert_response :unauthorized
      assert_not @user.reload.pro?
    end
  end

  test "accepts request with valid authorization when secret is configured" do
    secret = "test-webhook-secret"
    with_webhook_secret(secret) do
      post @webhook_url,
        params: webhook_payload(
          app_user_id: @user.id,
          entitlement_active: true,
          expires_date: 1.month.from_now.iso8601
        ),
        headers: { "Authorization" => secret },
        as: :json

      assert_response :ok
      assert @user.reload.pro?
    end
  end

  test "fails closed with 503 when no webhook secret is configured" do
    ENV.delete("REVENUECAT_WEBHOOK_SECRET")

    Rails.application.credentials.stub(:dig, nil) do
      post @webhook_url,
        params: webhook_payload(app_user_id: @user.id, entitlement_active: true),
        headers: { "Authorization" => "" },
        as: :json
    end

    assert_response :service_unavailable
    assert_not @user.reload.pro?
  end

  test "empty ENV secret does not shadow credentials secret" do
    ENV["REVENUECAT_WEBHOOK_SECRET"] = ""

    Rails.application.credentials.stub(:dig, ->(*keys) { keys == [ :revenuecat, :webhook_secret ] ? "creds-secret" : nil }) do
      post @webhook_url,
        params: webhook_payload(app_user_id: @user.id, entitlement_active: true),
        headers: { "Authorization" => "" },
        as: :json
      assert_response :unauthorized
      assert_not @user.reload.pro?

      post @webhook_url,
        params: webhook_payload(
          app_user_id: @user.id,
          entitlement_active: true,
          expires_date: 1.month.from_now.iso8601
        ),
        headers: { "Authorization" => "creds-secret" },
        as: :json
      assert_response :ok
      assert @user.reload.pro?
    end
  end

  test "non-entitlement events return 200 without mutating pro status" do
    @user.update!(pro: true)

    %w[TEST SUBSCRIBER_ALIAS UNKNOWN_EVENT].each do |event_type|
      post @webhook_url,
        params: webhook_payload(
          app_user_id: @user.id,
          entitlement_active: false,
          type: event_type
        ),
        headers: @auth_headers,
        as: :json

      assert_response :ok
      assert @user.reload.pro?, "#{event_type} should not clear pro"
    end
  end

  test "TRANSFER clears pro on transferred_from user and grants pro on transferred_to user" do
    recipient = users(:two)
    @user.update!(pro: true)
    recipient.update!(pro: false)

    post @webhook_url,
      params: {
        api_version: "1.0",
        event: {
          type: "TRANSFER",
          id: "evt-transfer-1",
          event_timestamp_ms: 1_700_000_500_000,
          transferred_from: [ @user.id.to_s ],
          transferred_to: [ recipient.id.to_s ]
        }
      },
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert_not @user.reload.pro?
    assert recipient.reload.pro?
  end

  test "noncanonical numeric-prefix app_user_id does not match local user" do
    @user.update!(pro: false)

    post @webhook_url,
      params: webhook_payload(
        app_user_id: "#{@user.id}-external",
        entitlement_active: true,
        expires_date: 1.month.from_now.iso8601
      ),
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert_not @user.reload.pro?
  end

  test "stale older event_timestamp_ms does not overwrite a newer event without cache" do
    newer_ts = 1_700_000_200_000
    older_ts = 1_700_000_100_000

    post @webhook_url,
      params: webhook_payload(
        app_user_id: @user.id,
        entitlement_active: true,
        expires_date: 1.month.from_now.iso8601,
        id: "evt-newer",
        event_timestamp_ms: newer_ts
      ),
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert @user.reload.pro?
    assert_equal newer_ts, @user.revenuecat_last_event_at_ms

    post @webhook_url,
      params: webhook_payload(
        app_user_id: @user.id,
        entitlement_active: false,
        type: "EXPIRATION",
        id: "evt-older",
        event_timestamp_ms: older_ts
      ),
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert @user.reload.pro?
    assert_equal newer_ts, @user.revenuecat_last_event_at_ms
  end

  test "duplicate event id is ignored durably in the database" do
    assert_difference "RevenuecatWebhookEvent.count", 1 do
      post @webhook_url,
        params: webhook_payload(
          app_user_id: @user.id,
          entitlement_active: true,
          expires_date: 1.month.from_now.iso8601,
          id: "evt-dup-1",
          event_timestamp_ms: 1_700_000_100_000
        ),
        headers: @auth_headers,
        as: :json
    end

    assert_response :ok
    assert @user.reload.pro?

    # Replaying the same event ID with different entitlement payload should be ignored
    assert_no_difference "RevenuecatWebhookEvent.count" do
      post @webhook_url,
        params: webhook_payload(
          app_user_id: @user.id,
          entitlement_active: false,
          id: "evt-dup-1",
          event_timestamp_ms: 1_700_000_200_000
        ),
        headers: @auth_headers,
        as: :json
    end

    assert_response :ok
    assert @user.reload.pro?
    assert_equal 1_700_000_100_000, @user.revenuecat_last_event_at_ms
  end

  test "duplicate TRANSFER event id is ignored and stale recipient timestamp is preserved" do
    recipient = users(:two)
    @user.update!(pro: true, revenuecat_last_event_at_ms: 1_700_000_100_000)
    recipient.update!(pro: true, revenuecat_last_event_at_ms: 1_700_000_900_000)

    payload = {
      api_version: "1.0",
      event: {
        type: "TRANSFER",
        id: "evt-transfer-dup",
        event_timestamp_ms: 1_700_000_500_000,
        transferred_from: [ @user.id.to_s ],
        transferred_to: [ recipient.id.to_s ]
      }
    }

    assert_difference "RevenuecatWebhookEvent.count", 1 do
      post @webhook_url, params: payload, headers: @auth_headers, as: :json
    end

    assert_response :ok
    assert_not @user.reload.pro?
    assert_equal 1_700_000_500_000, @user.revenuecat_last_event_at_ms
    assert recipient.reload.pro?
    assert_equal 1_700_000_900_000, recipient.revenuecat_last_event_at_ms

    @user.update_column(:pro, true)

    assert_no_difference "RevenuecatWebhookEvent.count" do
      post @webhook_url, params: payload, headers: @auth_headers, as: :json
    end

    assert_response :ok
    assert @user.reload.pro?
  end

  test "rolls back webhook event record when user update fails so retry succeeds" do
    original = User.instance_method(:update!)
    User.define_method(:update!) { |*| raise ActiveRecord::StatementInvalid, "transient db error" }

    begin
      assert_raises(ActiveRecord::StatementInvalid) do
        post @webhook_url,
          params: webhook_payload(
            app_user_id: @user.id,
            entitlement_active: true,
            expires_date: 1.month.from_now.iso8601,
            id: "evt-retryable",
            event_timestamp_ms: 1_700_000_300_000
          ),
          headers: @auth_headers,
          as: :json
      end
    ensure
      User.define_method(:update!, original)
    end

    assert_not RevenuecatWebhookEvent.exists?(event_id: "evt-retryable")
    assert_not @user.reload.pro?

    post @webhook_url,
      params: webhook_payload(
        app_user_id: @user.id,
        entitlement_active: true,
        expires_date: 1.month.from_now.iso8601,
        id: "evt-retryable",
        event_timestamp_ms: 1_700_000_300_000
      ),
      headers: @auth_headers,
      as: :json

    assert_response :ok
    assert RevenuecatWebhookEvent.exists?(event_id: "evt-retryable")
    assert @user.reload.pro?
  end

  private

  def with_webhook_secret(secret)
    previous = ENV["REVENUECAT_WEBHOOK_SECRET"]
    ENV["REVENUECAT_WEBHOOK_SECRET"] = secret
    yield
  ensure
    if previous.nil?
      ENV.delete("REVENUECAT_WEBHOOK_SECRET")
    else
      ENV["REVENUECAT_WEBHOOK_SECRET"] = previous
    end
  end

  def webhook_payload(app_user_id:, entitlement_active:, expires_date: nil, type: "INITIAL_PURCHASE", id: nil, event_timestamp_ms: nil)
    entitlement_ids = entitlement_active ? [ "Hauptgang Pro" ] : []
    expiration_at_ms = expires_date ? (Time.parse(expires_date).to_f * 1000).to_i : nil

    event = {
      type: type,
      app_user_id: app_user_id.to_s,
      entitlement_ids: entitlement_ids,
      expiration_at_ms: expiration_at_ms,
      product_id: "yearly_v2"
    }
    event[:id] = id if id
    event[:event_timestamp_ms] = event_timestamp_ms if event_timestamp_ms

    {
      api_version: "1.0",
      event: event
    }
  end
end
