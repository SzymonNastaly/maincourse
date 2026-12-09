require "test_helper"

class PendingNotificationTest < ActiveSupport::TestCase
  setup do
    @owner = users(:one)
    @collab = users(:two)
    @cookbook = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: @cookbook, user: @owner, role: :owner)
    CookbookMembership.create!(cookbook: @cookbook, user: @collab, role: :collaborator)
    DeviceToken.register!(user: @collab, token: "collab-device-1", environment: "sandbox")
  end

  test "coalesces multiple events into a single bucket and enqueues one job" do
    assert_enqueued_jobs 1, only: DeliverPendingNotificationJob do
      3.times do |i|
        PendingNotification.record_event!(
          cookbook: @cookbook, actor: @owner, category: :shopping_list, event: { name: "item-#{i}" }
        )
      end
    end

    assert_equal 1, PendingNotification.count
    pending = PendingNotification.first
    assert_equal({ "counts" => { "shopping_added" => 3 } }, pending.payload)
    assert_not_nil pending.delivery_scheduled_at
  end

  test "combines meal_plan adds and votes in one bucket while keeping shopping_list separate" do
    PendingNotification.record_event!(
      cookbook: @cookbook, actor: @owner, category: :shopping_list, event: { name: "Milk" }
    )
    PendingNotification.record_event!(
      cookbook: @cookbook, actor: @owner, category: :meal_plan_activity,
      event: { kind: "entry_added", recipe_name: "Pasta" }
    )
    PendingNotification.record_event!(
      cookbook: @cookbook, actor: @owner, category: :meal_plan_activity,
      event: { kind: "vote", recipe_name: "Pasta" }
    )

    assert_equal 2, PendingNotification.count
    meal_plan_bucket = PendingNotification.find_by!(category: "meal_plan_activity")
    assert_equal({ "counts" => { "entry_added" => 1, "vote" => 1 } }, meal_plan_bucket.payload)
  end

  test "skips personal cookbooks, actors, and recipients without active device tokens" do
    assert_no_enqueued_jobs only: DeliverPendingNotificationJob do
      PendingNotification.record_event!(
        cookbook: @owner.personal_cookbook, actor: @owner, category: :shopping_list, event: { name: "X" }
      )
    end
    assert_equal 0, PendingNotification.count

    silent = User.create!(email_address: "silent@example.com", password: "password1234")
    CookbookMembership.create!(cookbook: @cookbook, user: silent, role: :collaborator)

    PendingNotification.record_event!(
      cookbook: @cookbook, actor: @owner, category: :shopping_list, event: { name: "Milk" }
    )

    assert_equal [ @collab.id ], PendingNotification.pluck(:recipient_id)
  end
end
