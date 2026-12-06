RubyLLM.configure do |config|
  # Use a dummy key in test environment (WebMock intercepts all HTTP requests)
  # This satisfies RubyLLM's configuration validation without exposing real credentials
  config.openrouter_api_key = if Rails.env.test?
    "test-dummy-key"
  else
    Rails.application.credentials.dig(:openrouter, :api_key)
  end

  # Bound HTTP timeout and retries so a hung LLM request cannot stall Solid
  # Queue worker threads for 15+ minutes (RubyLLM defaults to 300s / 3 retries).
  config.request_timeout = 30
  config.max_retries = 1
  config.retry_interval = 0.5
  config.retry_max_interval = 5
end
