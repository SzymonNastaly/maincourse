module Cookbooks
  class AcceptInvitation
    Result = Data.define(:status, :cookbook) do
      def accepted?
        status == :accepted
      end
    end

    def self.call(token:, user:)
      new(token:, user:).call
    end

    def initialize(token:, user:)
      @token = token
      @user = user
    end

    def call
      invitation = CookbookInvitation.active.includes(:cookbook).find_by(token: token)
      return Result.new(status: :unavailable, cookbook: nil) if invitation.nil?

      cookbook = invitation.cookbook
      return Result.new(status: :already_member, cookbook: cookbook) if member?(cookbook)

      claim_and_join(invitation, cookbook)
    end

    private

    attr_reader :token, :user

    def claim_and_join(invitation, cookbook)
      user.with_lock do
        next Result.new(status: :already_member, cookbook: cookbook) if member?(cookbook)
        next Result.new(status: :shared_cookbook_exists, cookbook: cookbook) if user.shared_cookbook.present?

        claimed = CookbookInvitation
          .where(id: invitation.id, status: :pending)
          .where("expires_at > ?", Time.current)
          .update_all(status: :accepted, updated_at: Time.current)

        next Result.new(status: :unavailable, cookbook: nil) unless claimed == 1

        CookbookMembership.create!(cookbook: cookbook, user: user, role: :collaborator)
        Result.new(status: :accepted, cookbook: cookbook)
      end
    end

    def member?(cookbook)
      cookbook.cookbook_memberships.exists?(user: user)
    end
  end
end
