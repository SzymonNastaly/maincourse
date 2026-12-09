require "test_helper"

class Notifications::DeliverTest < ActiveSupport::TestCase
  setup do
    @user = users(:one)
    @recipe = recipes(:one)
    @user.device_tokens.create!(token: "deliver-token", environment: "sandbox")
    @candidate = Notifications::Candidate.new(
      campaign: "resurface", recipe: @recipe, cookbook: @recipe.cookbook,
      body_key: "push.lifecycle.resurface", body_params: { recipe: @recipe.name }
    )
  end

  def stub_push(result)
    pushes = []
    stub = ->(**kwargs) { pushes << kwargs; result }
    Apns::Client.stub(:push, stub) { yield pushes }
  end

  def ok_result
    Apns::Client::Result.new(ok?: true, status: 200, reason: nil)
  end

  test "records delivery, sends custom payload, marks suggested, and renders per-device locale" do
    @user.device_tokens.find_by!(token: "deliver-token").update!(language: "de")
    @user.device_tokens.create!(token: "android-token", provider: "fcm", environment: "production", language: "pl")
    @user.device_tokens.create!(token: "old-ipad", environment: "sandbox")
    fcm_pushes = []
    fcm_stub = lambda do |**kwargs|
      fcm_pushes << kwargs
      Fcm::Client::Result.new(ok?: true, status: 200, reason: nil)
    end

    delivery = nil
    stub_push(ok_result) do |apns_pushes|
      Fcm::Client.stub(:push, fcm_stub) do
        I18n.with_locale(:pl) do
          assert_difference -> { NotificationDelivery.count }, 1 do
            delivery = Notifications::Deliver.new(user: @user, candidate: @candidate).call
          end
          assert_equal :pl, I18n.locale
        end
      end

      assert_equal "resurface", delivery.campaign
      assert_equal @recipe.id, delivery.recipe_id
      assert_not_nil delivery.sent_at

      custom = apns_pushes.first[:custom]
      assert_equal delivery.id, custom[:delivery_id]
      assert_equal "resurface", custom[:campaign]
      assert_equal @recipe.id, custom[:recipe_id]

      bodies = apns_pushes.to_h { |push| [ push[:token], push[:aps][:alert][:body] ] }
      assert_equal "Du hast „#{@recipe.name}“ vor einer Weile gespeichert. Diese Woche kochen?", bodies["deliver-token"]
      assert_equal %(You saved "#{@recipe.name}" a while back. Cook it this week?), bodies["old-ipad"]
    end

    assert_equal "Przepis „#{@recipe.name}” czeka już od dłuższego czasu. Ugotujesz go w tym tygodniu?",
                 fcm_pushes.first[:alert][:body]

    engagement = RecipeEngagement.find_by(user_id: @user.id, recipe_id: @recipe.id)
    assert_equal 1, engagement.suggested_count
    assert_not_nil engagement.last_suggested_at
  end

  test "isolates provider failures and prunes invalid FCM tokens without affecting APNs" do
    invalid_fcm = @user.device_tokens.create!(token: "invalid-android", provider: "fcm", environment: "production")
    rejected = Fcm::Client::Result.new(ok?: false, status: 404, reason: "UNREGISTERED")

    stub_push(ok_result) do
      Fcm::Client.stub(:push, rejected) do
        assert_not_nil Notifications::Deliver.new(user: @user, candidate: @candidate).call
      end
    end

    assert_not DeviceToken.exists?(invalid_fcm.id)
    assert DeviceToken.exists?(token: "deliver-token", provider: "apns")

    @user.device_tokens.create!(token: "android-token", provider: "fcm", environment: "production")
    stub_push(ok_result) do
      Fcm::Client.stub(:push, ->(**) { raise Fcm::Client::MissingCredentialsError, "not configured" }) do
        assert_not_nil Notifications::Deliver.new(user: @user, candidate: @candidate).call
      end
    end

    assert_equal 2, @user.device_tokens.count
  end

  test "prunes invalid token and records no delivery or suggestion when every push fails" do
    rejected = Apns::Client::Result.new(ok?: false, status: 410, reason: "Unregistered")

    stub_push(rejected) do |pushes|
      delivery = Notifications::Deliver.new(user: @user, candidate: @candidate).call

      assert_nil delivery
      assert_equal 1, pushes.size
    end

    assert_equal 0, NotificationDelivery.where(user: @user).count
    assert_equal 0, @user.device_tokens.count
    assert_nil RecipeEngagement.find_by(user_id: @user.id, recipe_id: @recipe.id)
  end

  test "discards a candidate whose cookbook the user is no longer a member of" do
    other_cookbook = cookbooks(:two_personal)
    candidate = Notifications::Candidate.new(
      campaign: "stale_shopping_list", recipe: nil, cookbook: other_cookbook,
      body_key: "push.lifecycle.stale_shopping_list", body_params: { count: 3 }
    )

    stub_push(ok_result) do |pushes|
      delivery = Notifications::Deliver.new(user: @user, candidate: candidate).call

      assert_nil delivery
      assert_equal 0, pushes.size
    end

    assert_equal 0, NotificationDelivery.where(user: @user).count
  end
end
