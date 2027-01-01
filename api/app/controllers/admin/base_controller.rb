module Admin
  # The base controller of the admin UI of the owner. That UI is the one part of this app that renders
  # full HTML pages and not widget fragments. It inherits from ActionController::Base directly, as
  # each other controller here does, thus it does not use the modern-browser check.
  class BaseController < ActionController::Base
    include Authentication
    include OwnerFacing

    layout "admin"

    before_action :require_owner!
    # ⚠️ HTML only. A JSON action and an image action render no layout, and the status poll of the
    # Course maps page and the previews of the Posts page call those many times.
    before_action :load_nav, if: -> { request.format.html? }

    private

    # The state that the nav shows. It is here because the nav is on each admin page.
    #
    # ⚠️ Each value comes from Redis or from the environment. A request to another service here would
    # put its failure in the path of each page.
    # @return [void]
    def load_nav
      @nav = AdminNavPresenter.new(quarantine_count: SpamQuarantine.new.count,
                                   apps_needing_attention: connected_apps.needing_attention.size,
                                   place: Location.stored_name,
                                   published_at: SiteBuildJob.published_at,
                                   scheduled_at: SiteBuildJob.scheduled_at,
                                   time_zone: TimeZoneResolver.default)
    end

    # @return [ConnectedAppList] One list for each request, because the nav and the page both read it.
    def connected_apps
      @connected_apps ||= ConnectedAppList.new
    end
  end
end
