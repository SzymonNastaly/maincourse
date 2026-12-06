require "test_helper"
require "fugit"

class AuthorizationServer::PruneJobTest < ActiveJob::TestCase
  setup do
    @user = users(:one)
    @client = register_client("Claude")
  end

  test "a connection that has not refreshed for 90 days is ended, and a younger one is kept" do
    idle = travel_to(91.days.ago) { issue_token(@client) }
    recent = travel_to(89.days.ago) { issue_token(@client) }

    AuthorizationServer::PruneJob.perform_now

    assert_equal [ recent ], Doorkeeper::AccessToken.all.to_a
    assert_nil Doorkeeper::AccessToken.by_refresh_token(idle.plaintext_refresh_token)
  end

  test "revoked tokens, used codes and expired codes are deleted, and live ones are kept" do
    live_token = issue_token(@client)
    issue_token(@client).revoke
    fresh_code = issue_code(@client)
    issue_code(@client).revoke
    travel_to(6.minutes.ago) { issue_code(@client) }

    AuthorizationServer::PruneJob.perform_now

    assert_equal [ live_token ], Doorkeeper::AccessToken.all.to_a
    assert_equal [ fresh_code ], Doorkeeper::AccessGrant.all.to_a
  end

  test "clients older than a day without a connection or a pending code are deleted" do
    travel_to(91.days.ago) { issue_token(register_client("idle for 90 days")) }
    reauthorizing = nil
    travel_to(2.days.ago) do
      register_client("never authorized")
      issue_token(register_client("disconnected")).revoke
      issue_token(register_client("connected"))
      reauthorizing = register_client("authorizing again")
    end
    issue_code(reauthorizing)
    register_client("consent in progress today")

    AuthorizationServer::PruneJob.perform_now

    assert_equal [ "Claude", "authorizing again", "connected", "consent in progress today" ],
      Doorkeeper::Application.order(:name).pluck(:name)
  end

  test "the recurring schedule runs the job once a day" do
    entry = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "prune_oauth_connections")

    assert_equal AuthorizationServer::PruneJob, entry.fetch("class").constantize
    assert_equal "20 4 * * *", Fugit.parse(entry.fetch("schedule")).to_cron_s
  end

  private
    def register_client(name)
      Doorkeeper::Application.create!(name:, redirect_uri: "https://claude.ai/api/mcp/auth_callback", confidential: false)
    end

    def issue_token(client)
      Doorkeeper::AccessToken.create!(
        application: client, resource_owner_id: @user.id, scopes: "recipes", expires_in: 1.hour, use_refresh_token: true
      )
    end

    def issue_code(client)
      Doorkeeper::AccessGrant.create!(
        application: client, resource_owner_id: @user.id, scopes: "recipes", expires_in: 5.minutes,
        redirect_uri: client.redirect_uri
      )
    end
end
