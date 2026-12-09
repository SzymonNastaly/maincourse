require "test_helper"

class DeliverPendingNotificationJobTest < ActiveSupport::TestCase
  setup do
    @owner = users(:one)
    @collab = users(:two)
    @cookbook = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: @cookbook, user: @owner, role: :owner)
    CookbookMembership.create!(cookbook: @cookbook, user: @collab, role: :collaborator)
    @device = DeviceToken.register!(user: @collab, token: "device-1", environment: "sandbox")
  end

  test "delivers compact counter payloads for shopping list and meal plan activity and deletes pending rows" do
    shopping = PendingNotification.create!(
      cookbook: @cookbook, actor: @owner, recipient: @collab,
      category: "shopping_list",
      payload: { "counts" => { "shopping_added" => 4 } },
      delivery_scheduled_at: Time.current
    )
    meal_plan = PendingNotification.create!(
      cookbook: @cookbook, actor: @owner, recipient: @collab,
      category: "meal_plan_activity",
      payload: { "counts" => { "entry_added" => 3, "vote" => 2 } },
      delivery_scheduled_at: Time.current
    )

    pushes = []
    Apns::Client.stub :push, ->(**kwargs) {
      pushes << kwargs
      Apns::Client::Result.new(ok?: true, status: 200, reason: nil)
    } do
      DeliverPendingNotificationJob.new.perform(shopping.id)
      DeliverPendingNotificationJob.new.perform(meal_plan.id)
    end

    assert_nil PendingNotification.find_by(id: shopping.id)
    assert_nil PendingNotification.find_by(id: meal_plan.id)
    assert_equal @cookbook.id, pushes[0][:custom][:cookbook_id]
    assert_match(/Added 4 items/, pushes[0][:aps][:alert][:body])
    assert_match(/3 recipes/, pushes[1][:aps][:alert][:body])
    assert_match(/voted on 2/, pushes[1][:aps][:alert][:body])
  end

  test "renders shared-cookbook activity in each installation's language" do
    @device.update!(language: "pl")
    @owner.update!(name: "Ana")
    DeviceToken.register!(user: @collab, token: "device-2", environment: "sandbox", language: "de")
    pending = PendingNotification.create!(
      cookbook: @cookbook, actor: @owner, recipient: @collab,
      category: "shopping_list",
      payload: { "counts" => { "shopping_added" => 2 } },
      delivery_scheduled_at: Time.current
    )

    pushes = []
    Apns::Client.stub :push, ->(**kwargs) {
      pushes << kwargs
      Apns::Client::Result.new(ok?: true, status: 200, reason: nil)
    } do
      DeliverPendingNotificationJob.new.perform(pending.id)
    end

    alerts = pushes.to_h { |push| [ push[:token], push[:aps][:alert] ] }
    assert_equal "Dodano 2 pozycje do listy zakupów", alerts["device-1"][:body]
    assert_equal "Ana w „Shared”", alerts["device-1"][:title]
    assert_equal "2 Einträge zur Einkaufsliste hinzugefügt", alerts["device-2"][:body]
    assert_equal "Ana in „Shared“", alerts["device-2"][:title]
  end

  test "skips push delivery when recipient is no longer a cookbook member" do
    pending = PendingNotification.create!(
      cookbook: @cookbook, actor: @owner, recipient: @collab,
      category: "shopping_list",
      payload: { "counts" => { "shopping_added" => 2 } },
      delivery_scheduled_at: Time.current
    )
    @cookbook.cookbook_memberships.find_by!(user: @collab).destroy!

    pushed = false
    Apns::Client.stub :push, ->(**) {
      pushed = true
      Apns::Client::Result.new(ok?: true, status: 200, reason: nil)
    } do
      DeliverPendingNotificationJob.new.perform(pending.id)
    end

    assert_not pushed
    assert_nil PendingNotification.find_by(id: pending.id)
  end
end
