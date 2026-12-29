# Copies the route and the world of a Zwift activity from its Strava description to the ZwiftRoute
# and ZwiftWorld custom fields of Intervals.icu. Zwift writes them in Strava only, for example
# "🗺️ Tempus Fugit in Watopia", and Intervals.icu often copies the description before that.
#
# StravaActivityJob adds it to the queue for a new activity, and `rake zwift:backfill` for the old
# ones. The PUT sets the same two values each time, thus a retry is safe.
class ZwiftRouteJob < ApplicationJob
  # The answers that no retry can correct: a credential that is not valid, a scope that is absent,
  # an activity that is gone, or, for a 422, a custom field that Intervals.icu does not have.
  PERMANENT_STATUSES = [ 401, 403, 404, 422 ].freeze

  # @param activity_id [String] The Intervals.icu activity id.
  # @raise [PermanentError] On an answer in PERMANENT_STATUSES.
  def perform(activity_id)
    intervals = Intervals.new
    activity = intervals.activity!(activity_id)
    return unless ActivityDescription::Generator.zwift?(activity) && activity[:strava_id].present?

    strava = Strava.new
    unless strava.connected?
      Rails.logger.info("Zwift route: Strava is not connected — skipping activity #{activity_id}")
      return
    end

    route = ActivityDescription::Composer.zwift_route(strava.activity(activity[:strava_id])[:description])
    if route.nil?
      Rails.logger.info("Zwift route: no map line in the Strava description of activity #{activity_id}")
      return
    end

    fields = { ZwiftRoute: route[:route], ZwiftWorld: route[:world] }
    return if activity.slice(*fields.keys) == fields

    intervals.update_activity!(activity_id, fields)
    Rails.logger.info("Zwift route: activity #{activity_id} is #{route[:route]} in #{route[:world]}")
  rescue ApplicationService::HttpError => e
    raise unless PERMANENT_STATUSES.include?(e.status)

    raise PermanentError, "Zwift route of activity #{activity_id}: #{e.message}"
  end
end
