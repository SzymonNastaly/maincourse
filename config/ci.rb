# Run using bin/ci

CI.run do
  step "Setup", "bin/rails db:test:prepare"
  step "Contract: API errors", "bin/api-error-contract --check"

  step "Style: Ruby", "bin/rubocop"
  step "Style: iOS Lint", "bin/ios-lint"
  step "Style: iOS Format", "bin/ios-format --lint"

  step "Security: Gem audit", "bin/bundler-audit"
  step "Security: Importmap vulnerability audit", "bin/importmap audit"
  step "Security: Brakeman code analysis", "bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error"

  step "Tests: Rails", "bin/rails test"

  # Optional: set a green GitHub commit status to unblock PR merge.
  # Requires the `gh` CLI and `gh extension install basecamp/gh-signoff`.
  # if success?
  #   step "Signoff: All systems go. Ready for merge and deploy.", "gh signoff"
  # else
  #   failure "Signoff: CI failed. Do not merge or deploy.", "Fix the issues and try again."
  # end
end
