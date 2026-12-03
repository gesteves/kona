module Widgets
  # Gives the activity-stats markup. The live-update Stimulus controller of the static site puts it
  # in the page.
  class ActivityStatsController < BaseController
    def show
      strava = Strava.new
      render_widget(:show, ttl: 5.minutes) do
        @profile_url = strava.profile_url
        # `safely` separates the upstream call: a timeout gives "no data" and not a 500.
        @stats = safely("Strava") { strava.stats }
      end
    end
  end
end
