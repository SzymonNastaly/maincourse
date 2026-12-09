require "test_helper"

class CookbookMembershipTest < ActiveSupport::TestCase
  test "validates one owner per cookbook on create and update" do
    cookbook = Cookbook.create!(name: "Shared", personal: false)
    owner = CookbookMembership.create!(cookbook: cookbook, user: users(:one), role: :owner)
    collaborator = CookbookMembership.create!(cookbook: cookbook, user: users(:two), role: :collaborator)

    assert owner.update(updated_at: Time.current)

    collaborator.role = :owner
    assert_not collaborator.valid?
    assert_includes collaborator.errors[:role], "cookbook already has an owner"
  end

  test "database partial unique index prevents a second owner per cookbook" do
    cookbook = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: cookbook, user: users(:one), role: :owner)
    collaborator = CookbookMembership.create!(cookbook: cookbook, user: users(:two), role: :collaborator)

    assert_raises(ActiveRecord::RecordNotUnique) do
      collaborator.update_columns(role: CookbookMembership.roles[:owner])
    end
  end
end
