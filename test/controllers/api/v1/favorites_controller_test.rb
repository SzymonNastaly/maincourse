require "test_helper"

class Api::V1::FavoritesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = { "Authorization" => "Bearer #{@raw_token}" }
    @recipe = recipes(:one) # favorite: false
  end

  test "update and destroy toggle recipe favorite status" do
    assert_not @recipe.favorite

    put api_v1_recipe_favorite_url(@recipe), headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal @recipe.id, json["id"]
    assert json["favorite"]
    assert @recipe.reload.favorite

    delete api_v1_recipe_favorite_url(@recipe), headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_equal @recipe.id, json["id"]
    assert_not json["favorite"]
    assert_not @recipe.reload.favorite
  end

  test "update returns 404 for other user's recipe" do
    other_recipe = recipes(:two)

    put api_v1_recipe_favorite_url(other_recipe), headers: @auth_headers, as: :json

    assert_response :not_found
  end
end
