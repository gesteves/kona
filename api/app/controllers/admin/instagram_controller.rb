module Admin
  # Connects an Instagram account with the OAuth2 authorization code flow.
  #
  # It is the same round trip as the one of Threads: refer to ThreadsController.
  class InstagramController < BaseController
    include OauthState

    # GET /connected-apps/instagram/authorize
    def authorize
      url = Instagram.new.authorization_url(issue_oauth_state(:instagram), redirect_uri: instagram_callback_url)

      if url.nil?
        redirect_to connected_apps_path, status: :see_other,
                    alert: t("admin.instagram.flash.unconfigured")
      else
        redirect_to url, allow_other_host: true
      end
    end

    # GET /connected-apps/instagram/callback
    def callback
      return connection_denied(t("admin.instagram.flash.unauthorized", error: params[:error_description] || params[:error])) if params[:error].present?
      return connection_denied(t("admin.oauth.invalid_state")) unless valid_oauth_state?(:instagram, params[:state])

      if params[:code].present? && Instagram.new.connect!(params[:code], redirect_uri: instagram_callback_url)
        consume_oauth_state(:instagram)
        redirect_to connected_apps_path, notice: t("admin.instagram.flash.connected")
      else
        connection_denied(t("admin.instagram.flash.no_token"))
      end
    end

    # DELETE /connected-apps/instagram
    def destroy
      Instagram.new.disconnect!
      redirect_to connected_apps_path, status: :see_other, notice: t("admin.instagram.flash.disconnected")
    end

    private

    # Sends the owner back to the Connected apps page with the cause. This controller has no page
    # of its own.
    def connection_denied(message)
      redirect_to connected_apps_path, status: :see_other, alert: message
    end
  end
end
