class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  layout "authentication", only: [ :new ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_session_path, alert: t("web.flash.try_later") }

  def new
  end

  def create
    if user = User.authenticate_by(params.permit(:email_address, :password))
      authenticated_digest = user.password_digest
      issued = user.with_lock do
        next false unless user.password_digest == authenticated_digest

        start_new_session_for user
        true
      end
      return redirect_to after_authentication_url if issued
    end

    redirect_to new_session_path, alert: t("web.flash.invalid_credentials")
  end

  def destroy
    terminate_session
    redirect_to new_session_path, status: :see_other
  end
end
