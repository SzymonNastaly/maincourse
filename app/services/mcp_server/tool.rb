module McpServer
  # Base class of every tool in McpServer::TOOLS. A tool body gets `caller`,
  # calls a domain operation and returns `ok(text, **structured)`, or raises
  # Refusal. It never sees the request, the token or Doorkeeper.
  class Tool < MCP::Tool
    # The `code` in structuredContent.error. A Refusal with any other code
    # raises when it is built.
    REFUSALS = %i[
      import_limit_reached unknown_cookbook recipe_not_found recipe_still_importing invalid_url
      nothing_to_change nothing_to_add validation_failed internal_error
    ].freeze

    # Why Recipes::CoverImage skipped an image, as the end of a sentence.
    IMAGE_PROBLEMS = {
      not_https: "the link is not https",
      unsafe_url: "the link is not a public web address",
      fetch_failed: "it could not be downloaded",
      timeout: "the download took too long",
      not_an_image: "the file is not a JPEG, PNG, WebP, GIF, AVIF or HEIC image",
      empty: "the file is empty",
      too_large: "the file is larger than 15 MB"
    }.freeze

    class Refusal < StandardError
      attr_reader :code, :details

      def initialize(code, message, **details)
        raise ArgumentError, "unknown refusal code #{code.inspect}" unless REFUSALS.include?(code)

        super(message)
        @code = code
        @details = details
      end
    end

    class << self
      # The gem defaults an unset hint to its least safe value, so every tool
      # states both of these.
      def annotations(read_only_hint: nil, destructive_hint: nil, **hints)
        return super() if read_only_hint.nil? && destructive_hint.nil? && hints.empty?
        raise ArgumentError, "#{name} must set read_only_hint and destructive_hint" if read_only_hint.nil? || destructive_hint.nil?

        super({ read_only_hint:, destructive_hint:, **hints })
      end

      def call(server_context:, **arguments)
        caller = Caller.from(server_context.auth_info)
        caller.user.touch_last_active!
        I18n.with_locale(caller.user.communication_locale) { new(caller).call(**arguments) }
      rescue Refusal => refusal
        refuse(refusal.code, refusal.message, **refusal.details)
      rescue ActiveRecord::RecordInvalid => error
        messages = error.record.errors.full_messages
        refuse(:validation_failed, "#{messages.to_sentence}.", errors: messages)
      rescue ImportLimitable::LimitReached => error
        refuse(:import_limit_reached, import_limit_message(error), limit: error.limit, resets_on: error.resets_on.iso8601)
      rescue StandardError => error
        Rails.error.report(error, handled: true, source: "mcp", context: { tool: tool_name })
        refuse(:internal_error, "MainCourse could not complete this. Try again in a moment.")
      end

      private
        def refuse(code, message, **details)
          MCP::Tool::Response.new([ { type: "text", text: message } ], error: true,
            structured_content: { error: { code:, message:, **details } })
        end

        def import_limit_message(error)
          "The free plan's #{error.limit} recipes for this month are used up, so nothing was added. " \
            "More can be added from #{error.resets_on.strftime("%B %-d, %Y")}, or with MainCourse Pro: " \
            "#{Rails.application.routes.url_helpers.pro_url(**AuthorizationServer.url_options)}"
        end
    end

    def initialize(caller)
      @caller = caller
    end

    private
      attr_reader :caller

      def ok(text, **structured)
        MCP::Tool::Response.new([ { type: "text", text: } ], structured_content: structured)
      end

      def recipe_summary(recipe)
        { id: recipe.id, name: recipe.name, cookbook: recipe.cookbook.display_name, url: recipe_url(recipe) }
      end

      def recipe_url(recipe)
        Rails.application.routes.url_helpers.recipe_url(recipe, **AuthorizationServer.url_options)
      end

      def image_summary(outcome)
        outcome && { status: outcome.status, reason: outcome.reason }
      end

      def image_note(outcome)
        "\nThe image was not used: #{IMAGE_PROBLEMS.fetch(outcome.reason)}." if outcome && !outcome.attached?
      end

      # "45 min", "1 h 10 min", "2 h"
      def duration_text(minutes)
        hours, rest = minutes.divmod(60)
        [ ("#{hours} h" if hours.positive?), ("#{rest} min" if rest.positive? || hours.zero?) ].compact.join(" ")
      end
  end
end
