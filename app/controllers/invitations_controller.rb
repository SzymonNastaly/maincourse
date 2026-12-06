# The landing page for a cookbook invite link. Also the target of the iOS
# universal link, so it must keep working for signed-out visitors.
class InvitationsController < ApplicationController
  allow_unauthenticated_access only: :show
  layout "authentication"

  # Signed-out visitors still need Current.user resolved so the page can tell
  # "sign in first" from "you are already a member".
  prepend_before_action :resume_session, only: :show
  before_action :set_invitation

  def show
    response.headers["Cache-Control"] = "no-store"
    response.headers["Referrer-Policy"] = "no-referrer"

    # Coming back here after signing in is the whole point of the link.
    session[:return_to_after_authenticating] = request.url if Current.user.nil?

    @already_member = signed_in_member?
    @blocked_by_existing_shared = Current.user.present? &&
                                  Current.user.shared_cookbook.present? &&
                                  !@already_member
  end

  def accept
    result = Cookbooks::AcceptInvitation.call(token: params[:token], user: Current.user)

    case result.status
    when :unavailable
      redirect_to invite_path(params[:token]), alert: t("web.flash.invitation_unavailable")
    when :already_member
      switch_cookbook(result.cookbook)
      redirect_to recipes_path, notice: t("web.flash.already_in_cookbook", name: result.cookbook.display_name)
    when :shared_cookbook_exists
      redirect_to invite_path(params[:token]), alert: t("web.flash.leave_before_joining")
    when :accepted
      switch_cookbook(result.cookbook)
      redirect_to recipes_path, notice: t("web.flash.joined_cookbook", name: result.cookbook.name)
    end
  end

  def reject
    if @invitation
      CookbookInvitation
        .where(id: @invitation.id, status: :pending)
        .where("expires_at > ?", Time.current)
        .update_all(status: :rejected, updated_at: Time.current)
    end

    redirect_to recipes_path
  end

  private

  def set_invitation
    @token = params[:token]
    @invitation = CookbookInvitation.includes(:cookbook, :inviter).find_by(token: @token)
  end

  def signed_in_member?
    Current.user.present? && @invitation.present? &&
      @invitation.cookbook.cookbook_memberships.exists?(user: Current.user)
  end
end
