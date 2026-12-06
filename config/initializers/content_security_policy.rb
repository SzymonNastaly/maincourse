# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header
#
# Before enabling a policy with `form-action`: the OAuth consent form posts to
# /oauth/authorize and is redirected to the client (claude.ai, or a loopback
# port for Claude Code). Chrome applies `form-action` to that redirect, so
# `form-action 'self'` breaks every connection.

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src     :self
    policy.base_uri        :self
    policy.object_src      :none
    policy.frame_ancestors :none
    policy.font_src        :self, :https, :data
    policy.img_src         :self, :https, :data, :blob
    policy.script_src      :self
    policy.style_src       :self, :unsafe_inline

    connect_sources = [ :self, :wss ]
    connect_sources << :ws if Rails.env.local?
    policy.connect_src(*connect_sources)

    form_action_sources = [ :self, "https://appleid.apple.com", "https://accounts.google.com" ]
    form_action_sources << "com.getmaincourse.app.debug:" if Rails.env.local?
    policy.form_action(*form_action_sources)
  end

  # Generate per-request cryptographic nonces for permitted importmap and inline scripts.
  # Keep style-src out of nonce_directives so 'unsafe-inline' stays effective for
  # Turbo progress bar, dynamic inline styles, and Avo.
  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]

  # Automatically add `nonce` to `javascript_tag` and `javascript_include_tag`
  # when `script-src` is in `content_security_policy_nonce_directives`.
  config.content_security_policy_nonce_auto = true
end
