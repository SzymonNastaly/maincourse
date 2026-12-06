class PasswordsController < ApplicationController
  allow_unauthenticated_access
  layout "authentication", only: [ :new, :edit ]
  before_action :set_user_by_token, only: %i[ edit update ]
  rate_limit to: 10, within: 3.minutes, only: :create, with: -> { redirect_to new_password_path, alert: t("web.flash.try_later") }

  def new
  end

  def create
    email = params[:email_address]
    if email.is_a?(String) && (user = User.find_by(email_address: email))
      PasswordsMailer.reset(user).deliver_later
    end

    redirect_to new_session_path, notice: t("web.flash.password_reset_sent")
  end

  def edit
  end

  def update
    password_params = params.permit(:password, :password_confirmation)
    token_valid = true
    updated = false

    @user.with_lock do
      unless User.find_by_password_reset_token(params[:token]) == @user
        token_valid = false
        next
      end

      if password_params[:password].present? && @user.update(password_params)
        @user.revoke_all_credentials!
        updated = true
      end
    end

    if !token_valid
      redirect_to new_password_path, alert: t("web.flash.password_link_invalid")
    elsif updated
      @user.disconnect_cable_sessions!
      redirect_to new_session_path, notice: t("web.flash.password_reset")
    else
      alert = if password_params[:password].blank? || @user.errors.of_kind?(:password_confirmation, :confirmation)
        t("web.flash.passwords_mismatch")
      else
        @user.errors.full_messages.to_sentence.presence || t("web.flash.passwords_mismatch")
      end
      redirect_to edit_password_path(params[:token]), alert: alert
    end
  end

  private
    def set_user_by_token
      @user = User.find_by_password_reset_token!(params[:token])
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      redirect_to new_password_path, alert: t("web.flash.password_link_invalid")
    end
end
