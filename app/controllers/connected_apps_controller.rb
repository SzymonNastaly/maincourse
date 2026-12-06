class ConnectedAppsController < ApplicationController
  def destroy
    ConnectedApp.disconnect(user: Current.user, id: params[:id])
    redirect_to edit_settings_path, notice: t("web.connected_apps.disconnected"), status: :see_other
  end
end
