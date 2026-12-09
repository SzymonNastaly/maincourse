require "test_helper"

class CookbookInvitationTest < ActiveSupport::TestCase
  setup do
    @cookbook = Cookbook.create!(name: "Shared", personal: false)
    CookbookMembership.create!(cookbook: @cookbook, user: users(:one), role: :owner)
  end

  test "active scope returns pending non-expired invitations" do
    active = CookbookInvitation.create!(cookbook: @cookbook, inviter: users(:one))
    other_cookbook = Cookbook.create!(name: "Other Shared", personal: false)
    expired = CookbookInvitation.create!(cookbook: other_cookbook, inviter: users(:one))
    expired.update!(expires_at: 1.day.ago)
    accepted = CookbookInvitation.create!(cookbook: @cookbook, inviter: users(:one), status: :accepted)

    active_invitations = CookbookInvitation.active

    assert_includes active_invitations, active
    assert_not_includes active_invitations, expired
    assert_not_includes active_invitations, accepted
  end

  test "validates one pending invitation per cookbook" do
    first = CookbookInvitation.create!(cookbook: @cookbook, inviter: users(:one))
    assert first.update(expires_at: 6.days.from_now)

    second = CookbookInvitation.new(cookbook: @cookbook, inviter: users(:one))
    assert_not second.valid?
    assert_includes second.errors[:status], "cookbook already has a pending invitation"

    first.expired!
    assert second.valid?
  end
end
