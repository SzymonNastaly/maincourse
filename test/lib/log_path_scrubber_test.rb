require "test_helper"

class LogPathScrubberTest < ActiveSupport::TestCase
  test "scrub_path redacts password reset tokens while preserving /passwords/new" do
    assert_equal "/passwords/new", LogPathScrubber.scrub_path("/passwords/new")
    assert_equal "/passwords/new?locale=de", LogPathScrubber.scrub_path("/passwords/new?locale=de")
    assert_equal "/passwords/new.html", LogPathScrubber.scrub_path("/passwords/new.html")
    assert_equal "/passwords", LogPathScrubber.scrub_path("/passwords")

    assert_equal "/passwords/[FILTERED]", LogPathScrubber.scrub_path("/passwords/secret-tok--sig")
    assert_equal "/passwords/[FILTERED]/edit", LogPathScrubber.scrub_path("/passwords/secret-tok--sig/edit")
    assert_equal "/passwords/[FILTERED]/edit?locale=en", LogPathScrubber.scrub_path("/passwords/secret-tok/edit?locale=en")
    assert_equal "/passwords/[FILTERED]?locale=en", LogPathScrubber.scrub_path("/passwords/secret-tok?locale=en")
    assert_equal "/passwords/[FILTERED]/edit", LogPathScrubber.scrub_path("/passwords/new-secret-tok/edit")
  end

  test "scrub_path redacts web invitation tokens" do
    assert_equal "/invite/[FILTERED]", LogPathScrubber.scrub_path("/invite/abc123")
    assert_equal "/invite/[FILTERED]/accept", LogPathScrubber.scrub_path("/invite/abc123/accept")
    assert_equal "/invite/[FILTERED]/reject", LogPathScrubber.scrub_path("/invite/abc123/reject")
    assert_equal "/invite/[FILTERED]/accept?source=email", LogPathScrubber.scrub_path("/invite/abc123/accept?source=email")
  end

  test "scrub_path redacts API invitation and device tokens" do
    assert_equal "/api/v1/invitations/[FILTERED]", LogPathScrubber.scrub_path("/api/v1/invitations/abc123")
    assert_equal "/api/v1/invitations/[FILTERED]/accept", LogPathScrubber.scrub_path("/api/v1/invitations/abc123/accept")
    assert_equal "/api/v1/invitations/[FILTERED]/reject", LogPathScrubber.scrub_path("/api/v1/invitations/abc123/reject")

    assert_equal "/api/v1/device_tokens/[FILTERED]", LogPathScrubber.scrub_path("/api/v1/device_tokens/apns-tok-123")
    assert_equal "/api/v1/device_tokens/[FILTERED]", LogPathScrubber.scrub_path("/api/v1/device_tokens/fcm:tok.123-abc_xyz")
    assert_equal "/api/v1/device_tokens", LogPathScrubber.scrub_path("/api/v1/device_tokens")
    assert_equal "/api/v1/cookbooks/42/invitations", LogPathScrubber.scrub_path("/api/v1/cookbooks/42/invitations")
  end

  test "scrub_path leaves unrelated routes and non-strings untouched" do
    assert_equal "/recipes/42", LogPathScrubber.scrub_path("/recipes/42")
    assert_equal "/session/new", LogPathScrubber.scrub_path("/session/new")
    assert_nil LogPathScrubber.scrub_path(nil)
    assert_equal 123, LogPathScrubber.scrub_path(123)
  end

  test "scrub_url and scrub_path handle full URLs, query strings, fragments, and idempotency" do
    url = "https://app.getmaincourse.com/passwords/secret-tok/edit?utm=1#top"
    expected = "https://app.getmaincourse.com/passwords/[FILTERED]/edit?utm=1#top"

    assert_equal expected, LogPathScrubber.scrub_url(url)
    assert_equal expected, LogPathScrubber.scrub_path(url)
    assert_equal expected, LogPathScrubber.scrub_url(expected)

    assert_equal "https://app.getmaincourse.com/passwords/new",
      LogPathScrubber.scrub_url("https://app.getmaincourse.com/passwords/new")
    assert_equal "https://app.getmaincourse.com:3000/invite/[FILTERED]/accept",
      LogPathScrubber.scrub_url("https://app.getmaincourse.com:3000/invite/tok999/accept")
    assert_equal "https://app.getmaincourse.com/api/v1/device_tokens/[FILTERED]",
      LogPathScrubber.scrub_url("https://app.getmaincourse.com/api/v1/device_tokens/apns-tok-123")
  end

  test "sentry before_send scrubs error event request, referer, transaction, breadcrumbs, and strips PII headers" do
    config = Sentry::Configuration.new
    event = Sentry::ErrorEvent.new(configuration: config)
    event.user[:ip_address] = "203.0.113.10"
    event.transaction = "/passwords/secret-tok/edit"
    event.rack_env = {
      "REQUEST_METHOD" => "GET",
      "rack.url_scheme" => "https",
      "HTTP_HOST" => "app.getmaincourse.com",
      "PATH_INFO" => "/passwords/secret-tok/edit",
      "HTTP_REFERER" => "https://app.getmaincourse.com/invite/inv-secret/accept",
      "HTTP_COOKIE" => "_hauptgang_session=secret",
      "HTTP_AUTHORIZATION" => "Bearer secret-jwt"
    }

    buffer = Sentry::BreadcrumbBuffer.new
    buffer.record(Sentry::Breadcrumb.new(
      category: "process_action.action_controller",
      data: { path: "/api/v1/invitations/inv-tok/accept" }
    ))
    buffer.record(Sentry::Breadcrumb.new(
      category: "redirect_to.action_controller",
      data: { location: "https://app.getmaincourse.com/passwords/reset-tok/edit" }
    ))
    buffer.record(Sentry::Breadcrumb.new(
      category: "net.http",
      data: { url: "https://app.getmaincourse.com/api/v1/device_tokens/apns-tok-123" },
      message: "DELETE https://app.getmaincourse.com/api/v1/device_tokens/apns-tok-123"
    ))
    event.breadcrumbs = buffer

    result = Sentry.configuration.before_send.call(event, {})

    assert_same event, result
    assert_nil event.user[:ip_address]
    assert_nil event.request.headers["Cookie"]
    assert_nil event.request.headers["Authorization"]
    assert_equal "https://app.getmaincourse.com/passwords/[FILTERED]/edit", event.request.url
    assert_equal "https://app.getmaincourse.com/invite/[FILTERED]/accept", event.request.headers["Referer"]
    assert_equal "/passwords/[FILTERED]/edit", event.transaction

    crumbs = event.breadcrumbs.members
    assert_equal "/api/v1/invitations/[FILTERED]/accept", crumbs[0].data[:path]
    assert_equal "https://app.getmaincourse.com/passwords/[FILTERED]/edit", crumbs[1].data[:location]
    assert_equal "https://app.getmaincourse.com/api/v1/device_tokens/[FILTERED]", crumbs[2].data[:url]
    assert_equal "DELETE https://app.getmaincourse.com/api/v1/device_tokens/[FILTERED]", crumbs[2].message
  end

  test "sentry before_send_transaction scrubs spans, trace context, and request data" do
    config = Sentry::Configuration.new
    transaction = Sentry::Transaction.new(name: "/invite/tok-123/accept", op: "http.server")
    transaction.set_data(:path, "/invite/tok-123/accept")

    controller_span = transaction.start_child(op: "view.process_action.action_controller", description: "InvitationsController#accept")
    controller_span.set_data(:path, "/invite/tok-123/accept")
    controller_span.finish

    http_span = transaction.start_child(op: "http.client", description: "GET https://app.getmaincourse.com/api/v1/invitations/tok-123")
    http_span.set_data("url", "https://app.getmaincourse.com/api/v1/invitations/tok-123")
    http_span.finish

    transaction.finish

    event = Sentry::TransactionEvent.new(configuration: config, transaction: transaction)
    event.rack_env = {
      "REQUEST_METHOD" => "POST",
      "rack.url_scheme" => "https",
      "HTTP_HOST" => "app.getmaincourse.com",
      "PATH_INFO" => "/invite/tok-123/accept",
      "HTTP_REFERER" => "https://app.getmaincourse.com/invite/tok-123"
    }

    result = Sentry.configuration.before_send_transaction.call(event, {})

    assert_same event, result
    assert_equal "/invite/[FILTERED]/accept", event.transaction
    assert_equal "https://app.getmaincourse.com/invite/[FILTERED]/accept", event.request.url
    assert_equal "https://app.getmaincourse.com/invite/[FILTERED]", event.request.headers["Referer"]
    assert_equal "/invite/[FILTERED]/accept", event.contexts[:trace][:data][:path]
    assert_equal "/invite/[FILTERED]/accept", event.spans[0][:data][:path]
    assert_equal "InvitationsController#accept", event.spans[0][:description]
    assert_equal "GET https://app.getmaincourse.com/api/v1/invitations/[FILTERED]", event.spans[1][:description]
    assert_equal "https://app.getmaincourse.com/api/v1/invitations/[FILTERED]", event.spans[1][:data]["url"]
  end

  test "sentry before_breadcrumb scrubs path, location, url, and message" do
    crumb = Sentry::Breadcrumb.new(
      category: "redirect_to.action_controller",
      data: {
        path: "/passwords/secret-tok/edit",
        location: "https://app.getmaincourse.com/invite/tok-456/reject",
        url: "https://app.getmaincourse.com/api/v1/device_tokens/apns-tok-123"
      },
      message: "Redirected from /passwords/secret-tok/edit to /passwords/new"
    )

    result = Sentry.configuration.before_breadcrumb.call(crumb, {})

    assert_same crumb, result
    assert_equal "/passwords/[FILTERED]/edit", crumb.data[:path]
    assert_equal "https://app.getmaincourse.com/invite/[FILTERED]/reject", crumb.data[:location]
    assert_equal "https://app.getmaincourse.com/api/v1/device_tokens/[FILTERED]", crumb.data[:url]
    assert_equal "Redirected from /passwords/[FILTERED]/edit to /passwords/new", crumb.message
  end

  test "sentry before_send_log scrubs path and location attributes on LogEvent" do
    log = Sentry::LogEvent.new(
      level: :info,
      body: "PasswordsController#edit",
      attributes: {
        controller: "PasswordsController",
        action: "edit",
        method: "GET",
        path: "/passwords/secret-tok/edit",
        location: "https://app.getmaincourse.com/invite/tok-789/accept"
      }
    )

    result = Sentry.configuration.before_send_log.call(log)

    assert_same log, result
    assert_equal "/passwords/[FILTERED]/edit", log.attributes[:path]
    assert_equal "https://app.getmaincourse.com/invite/[FILTERED]/accept", log.attributes[:location]
    assert_equal "PasswordsController#edit", log.body
  end

  test "filter_redirect includes capability token path prefixes" do
    filter_redirect = Rails.application.config.filter_redirect

    assert_includes filter_redirect, "/passwords/"
    assert_includes filter_redirect, "/invite/"
    assert_includes filter_redirect, "/invitations/"
    assert_includes filter_redirect, "/device_tokens/"
  end

  test "scrubs repeated slashes, unreserved percent encodings, and strips referer queries" do
    assert_equal "//passwords//[FILTERED]/edit", LogPathScrubber.scrub_path("//passwords//tok-123/edit")
    assert_equal "/passwords/[FILTERED]/edit", LogPathScrubber.scrub_path("/%70asswords/tok-123/edit")

    headers = { "Referer" => "https://app.getmaincourse.com/android/apple/sign_in?transaction_id=secret-handle#frag" }
    LogPathScrubber.scrub_request_headers(headers)
    assert_equal "https://app.getmaincourse.com/android/apple/sign_in", headers["Referer"]
  end
end
