module LogPathScrubber
  REDACTED = "[FILTERED]"
  URL_PATTERN = /\A([a-z][a-z0-9+.-]*:\/\/[^\/?#]+)(\/.*)\z/i
  EMBEDDED_URL_PATTERN = %r{https?://[^\s"'<>]+}i
  EMBEDDED_PATH_PATTERN = %r{(?:\A|(?<=[\s"'(=]))/(?:passwords|invite|api/v1/(?:invitations|device_tokens))/[^\s"'<>]+}

  PATH_PATTERNS = [
    %r{\A(/+passwords/+)(?!new(?:\z|[/?#.]))([^/?#]+)}i,
    %r{\A(/+invite/+)([^/?#]+)}i,
    %r{\A(/+api/+v1/+invitations/+)([^/?#]+)}i,
    %r{\A(/+api/+v1/+device_tokens/+)([^/?#]+)}i
  ].freeze

  SENSITIVE_DATA_KEYS = [ :path, :location, :url, "path", "location", "url" ].freeze

  module_function

  def scrub_path(value)
    return value unless value.is_a?(String)

    if (match = URL_PATTERN.match(value))
      "#{match[1]}#{scrub_relative_path(match[2])}"
    else
      scrub_relative_path(value)
    end
  end

  def scrub_url(value)
    scrub_path(value)
  end

  def scrub_text(value)
    return value unless value.is_a?(String)

    scrubbed = value.gsub(EMBEDDED_URL_PATTERN) { |url| scrub_url(url) }
    scrubbed.gsub(EMBEDDED_PATH_PATTERN) { |path| scrub_relative_path(path) }
  end

  def scrub_sentry_event(event)
    return event unless event

    scrub_event_request(event)
    scrub_event_transaction(event)
    scrub_event_spans(event)
    scrub_event_breadcrumbs(event)
    event
  end

  def scrub_sentry_breadcrumb(crumb)
    return crumb unless crumb

    if crumb.is_a?(Hash)
      scrub_breadcrumb_hash(crumb)
    else
      scrub_hash_keys(crumb.data) if crumb.respond_to?(:data)
      scrub_breadcrumb_message(crumb)
    end
    crumb
  end

  def scrub_sentry_log(log)
    return log unless log

    scrub_hash_keys(log.attributes) if log.respond_to?(:attributes)
    if log.respond_to?(:body) && log.respond_to?(:body=) && log.body.is_a?(String)
      log.body = scrub_text(log.body)
    end
    log
  end

  def scrub_relative_path(path)
    normalized = decode_unreserved_percent_encoding(path)
    PATH_PATTERNS.each do |pattern|
      return normalized.sub(pattern, "\\1#{REDACTED}") if pattern.match?(normalized)
    end
    path
  end

  def decode_unreserved_percent_encoding(value)
    value.gsub(/%([0-9A-Fa-f]{2})/) do |match|
      byte = Regexp.last_match(1).to_i(16)
      char = byte.chr(Encoding::ASCII_8BIT)
      char.match?(/\A[A-Za-z0-9\-._~]\z/) ? char : match
    end
  end

  def scrub_event_request(event)
    return unless event.respond_to?(:request) && event.request

    request = event.request
    if request.respond_to?(:url) && request.respond_to?(:url=) && request.url.is_a?(String)
      request.url = scrub_url(request.url)
    end
    scrub_request_headers(request.headers) if request.respond_to?(:headers)
  end

  def scrub_request_headers(headers)
    return unless headers.is_a?(Hash) && !headers.frozen?

    headers.each do |key, value|
      next unless key.to_s.casecmp?("referer") && value.is_a?(String)

      headers[key] = scrub_url(value.split(/[?#]/, 2).first)
    end
  end

  def scrub_event_transaction(event)
    if event.respond_to?(:transaction) && event.respond_to?(:transaction=) && event.transaction.is_a?(String)
      event.transaction = scrub_path(event.transaction)
    end

    return unless event.respond_to?(:contexts) && event.contexts.is_a?(Hash)

    scrub_span(event.contexts[:trace]) if event.contexts[:trace]
    scrub_span(event.contexts["trace"]) if event.contexts["trace"]
  end

  def scrub_event_spans(event)
    return unless event.respond_to?(:spans) && event.spans.respond_to?(:each)

    event.spans.each { |span| scrub_span(span) }
  end

  def scrub_span(span)
    if span.is_a?(Hash)
      scrub_span_hash(span)
    else
      scrub_span_object(span)
    end
  end

  def scrub_span_hash(span)
    scrub_hash_keys(span[:data])
    scrub_hash_keys(span["data"])
    return if span.frozen?

    span[:description] = scrub_text(span[:description]) if span[:description].is_a?(String)
    span["description"] = scrub_text(span["description"]) if span["description"].is_a?(String)
  end

  def scrub_span_object(span)
    scrub_hash_keys(span.data) if span.respond_to?(:data)
    return unless span.respond_to?(:description) && span.respond_to?(:set_description)
    return unless span.description.is_a?(String)

    span.set_description(scrub_text(span.description))
  end

  def scrub_event_breadcrumbs(event)
    return unless event.respond_to?(:breadcrumbs) && event.breadcrumbs

    breadcrumbs = event.breadcrumbs
    items = breadcrumbs.is_a?(Hash) ? (breadcrumbs[:values] || breadcrumbs["values"]) : breadcrumbs
    return unless items.respond_to?(:each)

    items.each { |crumb| scrub_sentry_breadcrumb(crumb) }
  end

  def scrub_breadcrumb_hash(crumb)
    scrub_hash_keys(crumb[:data])
    scrub_hash_keys(crumb["data"])
    return if crumb.frozen?

    crumb[:message] = scrub_text(crumb[:message]) if crumb[:message].is_a?(String)
    crumb["message"] = scrub_text(crumb["message"]) if crumb["message"].is_a?(String)
  end

  def scrub_breadcrumb_message(crumb)
    return unless crumb.respond_to?(:message) && crumb.respond_to?(:message=)
    return unless crumb.message.is_a?(String) && !crumb.message.empty?

    crumb.message = scrub_text(crumb.message)
  end

  def scrub_hash_keys(hash)
    return unless hash.is_a?(Hash) && !hash.frozen?

    SENSITIVE_DATA_KEYS.each do |key|
      next unless hash.key?(key) && hash[key].is_a?(String)

      hash[key] = scrub_url(hash[key])
    end
  end
end
