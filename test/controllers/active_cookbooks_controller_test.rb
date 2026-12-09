require "test_helper"

class ActiveCookbooksControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @personal = cookbooks(:one_personal)
    sign_in_as @user
  end

  test "switching remembers the choice" do
    create_shared_cookbook_for(@user)

    patch active_cookbook_path(cookbook_id: @personal.id)

    assert_equal @personal.id, session[:cookbook_id]
    assert_redirected_to recipes_path
  end

  test "switching refuses a cookbook the user is not a member of" do
    patch active_cookbook_path(cookbook_id: cookbooks(:two_personal).id)

    assert_nil session[:cookbook_id]
    assert_equal "That cookbook is not available.", flash[:alert]
  end

  test "switching from a recipe page returns to the list, not a dead link" do
    shared = create_shared_cookbook_for(@user)

    patch active_cookbook_path(cookbook_id: shared.id),
          headers: { "HTTP_REFERER" => recipe_url(recipes(:one)) }

    assert_redirected_to recipes_path
  end
end
