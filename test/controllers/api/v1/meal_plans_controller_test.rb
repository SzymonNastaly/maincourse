require "test_helper"

class Api::V1::MealPlansControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @cookbook = cookbooks(:one_personal)
    _token_record, @raw_token = ApiToken.generate_for(@user)
    @auth_headers = {
      "Authorization" => "Bearer #{@raw_token}",
      "X-Cookbook-Id" => @cookbook.id.to_s
    }
  end

  test "index returns meal plans for date range" do
    from = Date.today.iso8601
    to = Date.tomorrow.iso8601

    get api_v1_cookbook_meal_plans_url(@cookbook), params: { from: from, to: to }, headers: @auth_headers, as: :json

    assert_response :success
    json = response.parsed_body
    assert_kind_of Array, json
    assert json.length >= 1

    plan = json.find { |p| p["date"] == Date.today.iso8601 }
    assert_not_nil plan
    assert plan.key?("entries")
    assert plan.key?("selected_entry_id")
    assert plan.key?("selected_at")

    entry = plan["entries"].first
    assert entry.key?("id")
    assert entry.key?("recipe")
    assert entry.key?("proposed_by")
    assert entry.key?("vote_count")
    assert entry.key?("voted_by_current_user")
    assert entry["recipe"].key?("id")
    assert entry["recipe"].key?("name")

    voted_entry = plan["entries"].find { |e| e["id"] == meal_plan_entries(:today_entry_one).id }
    unvoted_entry = plan["entries"].find { |e| e["id"] == meal_plan_entries(:today_entry_three).id }
    assert voted_entry["voted_by_current_user"]
    assert_not unvoted_entry["voted_by_current_user"]
  end

  test "index resolves cookbook from route without X-Cookbook-Id header" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)
    recipe = shared.recipes.create!(name: "Shared Dish", user: @user)
    plan = shared.meal_plans.create!(date: Date.today)
    plan.entries.create!(recipe: recipe, proposed_by_user: @user)

    get api_v1_cookbook_meal_plans_url(shared),
      params: { from: Date.today.iso8601, to: Date.today.iso8601 },
      headers: { "Authorization" => "Bearer #{@raw_token}" },
      as: :json

    assert_response :success
    assert_equal 1, response.parsed_body.size
    assert_equal recipe.id, response.parsed_body.first["entries"].first["recipe"]["id"]
  end

  test "index rejects unauthorized route cookbook_id even without X-Cookbook-Id header" do
    other_cookbook = cookbooks(:two_personal)

    get api_v1_cookbook_meal_plans_url(other_cookbook),
      params: { from: Date.today.iso8601, to: Date.today.iso8601 },
      headers: { "Authorization" => "Bearer #{@raw_token}" },
      as: :json

    assert_response :forbidden
    assert_equal "forbidden", response.parsed_body["error_code"]
  end

  test "index rejects mismatched X-Cookbook-Id header" do
    shared = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: shared, user: @user, role: :owner)

    get api_v1_cookbook_meal_plans_url(shared),
      params: { from: Date.today.iso8601, to: Date.today.iso8601 },
      headers: @auth_headers,
      as: :json

    assert_response :forbidden
    assert_equal "forbidden", response.parsed_body["error_code"]
  end

  test "serializer omits entries referencing recipes from another cookbook" do
    plan = meal_plans(:today_plan)
    other_recipe = recipes(:two)
    dangling = MealPlanEntry.new(meal_plan: plan, recipe: other_recipe, proposed_by_user: @user)
    dangling.save!(validate: false)

    get api_v1_cookbook_meal_plans_url(@cookbook),
      params: { from: plan.date.iso8601, to: plan.date.iso8601 },
      headers: @auth_headers,
      as: :json

    assert_response :success
    recipe_ids = response.parsed_body.first["entries"].map { |e| e["recipe"]["id"] }
    assert_not_includes recipe_ids, other_recipe.id
  end
end
