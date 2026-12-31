module Admin
  # The first page of the admin: one card for each thing that can need the owner. The spam count and
  # the list of the apps come from BaseController, because the nav shows them on each page.
  #
  # ⚠️ The name says the page, but Rails must draw it at `/`, and never at `/home`. The scanner-noise
  # rule of the zone blocks the `/home/` prefix family on each host. Thus a route at the name of this
  # controller would give a 403 in production, and nowhere else.
  class HomeController < BaseController
    # GET /
    #
    # HomePresenter gives the reason that each value here comes from Redis.
    def show
      @home = HomePresenter.new(quarantine_count: @nav.quarantine_count, apps: connected_apps,
                                uploads_processing: UploadLibrary.new.processing_count,
                                tracks_processing: TrackLibrary.new.processing_count)
    end
  end
end
