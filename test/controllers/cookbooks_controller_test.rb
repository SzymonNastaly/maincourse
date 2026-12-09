require "test_helper"

class CookbooksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @personal = cookbooks(:one_personal)
    sign_in_as @user
  end

  # --- Create --------------------------------------------------------------

  test "create makes the shared cookbook and switches to it" do
    personal_recipes_before = @personal.recipes.count

    assert_difference "Cookbook.count", 1 do
      post cookbooks_path, params: { cookbook: { name: "Our Kitchen", move_personal_recipes: "0" } }
    end

    shared = @user.reload.shared_cookbook
    assert_equal "Our Kitchen", shared.name
    assert shared.owner?(@user)
    assert_equal shared.id, session[:cookbook_id]
    assert_equal personal_recipes_before, @personal.reload.recipes.count
    assert_redirected_to cookbooks_path
  end

  test "create can move the personal recipes, shopping list, and meal plans across" do
    assert_operator @personal.meal_plans.count, :>, 0

    post cookbooks_path, params: { cookbook: { name: "Our Kitchen", move_personal_recipes: "1" } }

    shared = @user.reload.shared_cookbook
    assert_equal 0, @personal.recipes.count
    assert_equal 0, @personal.shopping_list_items.count
    assert_equal 0, @personal.meal_plans.count
    assert_operator shared.recipes.count, :>, 0
    assert_operator shared.shopping_list_items.count, :>, 0
    assert_operator shared.meal_plans.count, :>, 0
  end

  # --- Destroy / leave -----------------------------------------------------

  test "the owner can delete the shared cookbook and falls back to personal" do
    shared = create_shared_cookbook_for(@user)

    assert_difference "Cookbook.count", -1 do
      delete cookbook_path(shared)
    end

    assert_equal @personal.id, session[:cookbook_id]
  end

  test "a collaborator cannot delete the cookbook" do
    shared = create_shared_cookbook_for(users(:two))
    join_cookbook(shared, @user)

    assert_no_difference "Cookbook.count" do
      delete cookbook_path(shared)
    end

    assert_equal "Only the owner can delete this cookbook.", flash[:alert]
  end

  test "a collaborator can leave and clears pending notifications" do
    shared = create_shared_cookbook_for(users(:two))
    join_cookbook(shared, @user)
    PendingNotification.create!(
      cookbook: shared, actor: users(:two), recipient: @user,
      category: "shopping_list", payload: { "counts" => { "shopping_added" => 1 } },
      delivery_scheduled_at: 5.minutes.from_now
    )

    assert_difference "CookbookMembership.count", -1 do
      post leave_cookbook_path(shared)
    end

    assert Cookbook.exists?(shared.id)
    assert_equal @personal.id, session[:cookbook_id]
    assert_equal 0, PendingNotification.where(cookbook: shared, recipient: @user).count
  end

  test "cannot touch a cookbook the user does not belong to" do
    assert_no_difference "Cookbook.count" do
      delete cookbook_path(cookbooks(:two_personal))
    end

    assert_equal "Cookbook not found.", flash[:alert]
  end

  # --- Invitations ---------------------------------------------------------

  test "the owner can generate an invite link, expiring the previous one" do
    shared = create_shared_cookbook_for(@user)
    old = shared.cookbook_invitations.create!(inviter: @user)

    assert_difference "CookbookInvitation.count", 1 do
      post cookbook_invitation_path(shared)
    end

    assert old.reload.expired?
    assert_equal 1, shared.cookbook_invitations.active.count
    assert_equal "Invite link created.", flash[:notice]
  end

  test "a collaborator cannot generate an invite link" do
    shared = create_shared_cookbook_for(users(:two))
    join_cookbook(shared, @user)

    assert_no_difference "CookbookInvitation.count" do
      post cookbook_invitation_path(shared)
    end

    assert_equal "Only the owner can invite people.", flash[:alert]
  end
end
