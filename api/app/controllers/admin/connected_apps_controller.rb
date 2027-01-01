module Admin
  # Lists the external apps whose credentials this app holds, and lets the owner connect one or
  # disconnect one. The page is a list, thus a new app needs only a new method in ConnectedAppList.
  class ConnectedAppsController < BaseController
    # GET /connected-apps
    #
    # ConnectedAppList decides which apps are on the page.
    def show
      @broken = connected_apps.needing_attention
      @sections = connected_apps.sections
    end
  end
end
