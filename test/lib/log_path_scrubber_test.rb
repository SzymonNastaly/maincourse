require "test_helper"

class LogPathScrubberTest < ActiveSupport::TestCase
  test "scrubs capability tokens in paths, URLs, and Referer headers while preserving safe routes" do
    {
      "/passwords/new?locale=de" => "/passwords/new?locale=de",
      "/passwords/secret-tok--sig/edit?locale=en" => "/passwords/[FILTERED]/edit?locale=en",
      "/%70asswords/tok-123/edit" => "/passwords/[FILTERED]/edit",
      "/invite/abc123/accept" => "/invite/[FILTERED]/accept",
      "/api/v1/invitations/abc123/reject" => "/api/v1/invitations/[FILTERED]/reject",
      "/api/v1/device_tokens/apns-tok-123" => "/api/v1/device_tokens/[FILTERED]",
      "/recipes/42" => "/recipes/42"
    }.each do |input, expected|
      assert_equal expected, LogPathScrubber.scrub_path(input)
    end
    assert_nil LogPathScrubber.scrub_path(nil)

    url = "https://app.getmaincourse.com/passwords/secret-tok/edit?utm=1#top"
    expected_url = "https://app.getmaincourse.com/passwords/[FILTERED]/edit?utm=1#top"
    assert_equal expected_url, LogPathScrubber.scrub_url(url)
    assert_equal expected_url, LogPathScrubber.scrub_url(expected_url)

    headers = { "Referer" => "https://app.getmaincourse.com/android/apple/sign_in?transaction_id=secret-handle#frag" }
    LogPathScrubber.scrub_request_headers(headers)
    assert_equal "https://app.getmaincourse.com/android/apple/sign_in", headers["Referer"]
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
end
