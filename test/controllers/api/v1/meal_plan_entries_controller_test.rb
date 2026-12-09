require "test_helper"

class Api::V1::MealPlanEntriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
    @recipe = recipes(:one)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = {
      "Authorization" => "Bearer #{@raw_token}",
      "X-Cookbook-Id" => @cookbook.id.to_s
    }
  end

  # ===================
  # CREATE
  # ===================

  test "create adds entry to meal plan" do
    recipe = @cookbook.recipes.create!(name: "New Recipe", user: @user)
    date = 10.days.from_now.to_date.iso8601

    assert_difference "MealPlanEntry.count", 1 do
      post date_entries_api_v1_cookbook_meal_plans_url(@cookbook, date),
        params: { recipe_id: recipe.id },
        headers: @auth_headers,
        as: :json
    end

    assert_response :created
    json = response.parsed_body
    assert_equal date, json["date"]
    assert json["entries"].any? { |e| e["recipe"]["id"] == recipe.id }
  end

  test "create blocks when plan is already selected" do
    selected_plan = meal_plans(:selected_plan)
    recipe = @cookbook.recipes.create!(name: "Blocked Recipe", user: @user)

    post date_entries_api_v1_cookbook_meal_plans_url(@cookbook, selected_plan.date.iso8601),
      params: { recipe_id: recipe.id },
      headers: @auth_headers,
      as: :json

    assert_response :unprocessable_entity
    assert_match "finalized", response.parsed_body["error"]
  end

  test "create returns 404 for recipe not in cookbook" do
    other_recipe = recipes(:two)
    date = Date.today.iso8601

    post date_entries_api_v1_cookbook_meal_plans_url(@cookbook, date),
      params: { recipe_id: other_recipe.id },
      headers: @auth_headers,
      as: :json

    assert_response :not_found
  end

  test "create rejects unauthorized route cookbook_id without header and mismatched header" do
    other_cookbook = cookbooks(:two_personal)

    post date_entries_api_v1_cookbook_meal_plans_url(other_cookbook, Date.today.iso8601),
      params: { recipe_id: @recipe.id },
      headers: { "Authorization" => "Bearer #{@raw_token}" },
      as: :json
    assert_response :forbidden

    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)
    post date_entries_api_v1_cookbook_meal_plans_url(shared, Date.today.iso8601),
      params: { recipe_id: @recipe.id },
      headers: @auth_headers,
      as: :json
    assert_response :forbidden
  end

  # ===================
  # DESTROY
  # ===================

  test "destroy removes entry" do
    entry = meal_plan_entries(:today_entry_three)

    assert_difference "MealPlanEntry.count", -1 do
      delete api_v1_meal_plan_entry_url(entry), headers: @auth_headers, as: :json
    end

    assert_response :no_content
  end

  test "destroy blocks when plan is selected" do
    entry = meal_plan_entries(:selected_entry)

    assert_no_difference "MealPlanEntry.count" do
      delete api_v1_meal_plan_entry_url(entry), headers: @auth_headers, as: :json
    end

    assert_response :unprocessable_entity
    assert_match "finalized", response.parsed_body["error"]
  end

  test "destroy returns 404 for entry in other cookbook" do
    entry = meal_plan_entries(:other_cookbook_entry)

    delete api_v1_meal_plan_entry_url(entry), headers: @auth_headers, as: :json

    assert_response :not_found
  end
end
