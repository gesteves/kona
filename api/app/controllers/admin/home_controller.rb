module Admin
  # The first page of the admin: what needs the owner, the newest activities, and what goes out next.
  # The spam count and the list of the apps come from BaseController, because the nav shows them on each
  # page.
  #
  # ⚠️ The name says the page, but Rails must draw it at `/`, and never at `/home`. The scanner-noise
  # rule of the zone blocks the `/home/` prefix family on each host. Thus a route at the name of this
  # controller would give a 403 in production, and nowhere else.
  class HomeController < BaseController
    # GET /
    #
    # HomePresenter gives the reason that each value here comes from Redis. The frame of the page gets
    # the activities from ShareCardsController#latest.
    def show
      @home = HomePresenter.new(quarantine_count: @nav.quarantine_count,
                                quarantine_expires_at: SpamQuarantine.new.next_expiry,
                                apps: connected_apps,
                                uploads: UploadLibrary.new.all,
                                tracks: TrackLibrary.new.all,
                                posts: ScheduledPost.all,
                                republish_at: @nav.scheduled_at,
                                published_at: @nav.published_at,
                                time_zone: TimeZoneResolver.default)
    end
  end
end
