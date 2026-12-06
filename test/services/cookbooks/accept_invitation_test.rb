require "test_helper"

class Cookbooks::AcceptInvitationTest < ActiveSupport::TestCase
  setup do
    @owner = users(:one)
    @invitee_a = users(:two)
    @invitee_b = User.create!(email_address: "invitee-b@example.com", password: "password1234")
    @shared = Cookbook.create!(name: "Shared Kitchen", personal: false)
    CookbookMembership.create!(cookbook: @shared, user: @owner, role: :owner)
    @invitation = @shared.cookbook_invitations.create!(inviter: @owner)
  end

  test "single-use invitation only grants membership to the first accepter" do
    first = Cookbooks::AcceptInvitation.call(token: @invitation.token, user: @invitee_a)
    second = Cookbooks::AcceptInvitation.call(token: @invitation.token, user: @invitee_b)

    assert_equal :accepted, first.status
    assert_equal :unavailable, second.status
    assert @shared.cookbook_memberships.exists?(user: @invitee_a)
    assert_not @shared.cookbook_memberships.exists?(user: @invitee_b)
  end

  test "aborts without creating membership if invitation was claimed before lock" do
    original_with_lock = @invitee_b.method(:with_lock)
    @invitee_b.define_singleton_method(:with_lock) do |&block|
      CookbookInvitation.where(id: @invitation_id_for_race).update_all(status: :accepted)
      original_with_lock.call(&block)
    end
    @invitee_b.instance_variable_set(:@invitation_id_for_race, @invitation.id)

    result = Cookbooks::AcceptInvitation.call(token: @invitation.token, user: @invitee_b)

    assert_equal :unavailable, result.status
    assert_not @shared.cookbook_memberships.exists?(user: @invitee_b)
  end
end
