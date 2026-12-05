module Admin
  # Lists the external apps whose credentials this app holds, and lets the owner connect one or
  # disconnect one. The page is a list, thus a new app needs only a new presenter at the end.
  class ConnectedAppsController < BaseController
    # GET /connected-apps
    #
    # ConnectedAppList decides which cards are on the page.
    def show
      @apps = ConnectedAppList.new.all
    end
  end
end
