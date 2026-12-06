class AccountsController < ApplicationController
  CONFIRMATION_PHRASE = "DELETE".freeze

  def show
    @user = Current.user
  end

  def destroy
    unless params[:confirmation].to_s.strip == CONFIRMATION_PHRASE
      return redirect_to account_path, alert: t("web.flash.type_delete", phrase: CONFIRMATION_PHRASE)
    end

    user = Current.user
    # Ownership of shared cookbooks transfers to the oldest remaining
    # collaborator (see User#handle_owned_cookbooks!); Apple refresh tokens
    # are captured in pending_apple_revocations inside destroy! and revoked
    # asynchronously after commit.
    user.destroy!
    terminate_session

    redirect_to new_session_path, notice: t("web.flash.account_deleted"), status: :see_other
  end
end
