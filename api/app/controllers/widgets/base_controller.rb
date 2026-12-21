module Widgets
  # The base controller of the /widgets/* endpoints, which give plain HTML fragments for the static
  # site. Each one needs the API_TOKEN bearer token, and the proxy of the web app adds it. Thus the
  # origin is closed to the public and a scanner gets a fast 401 before any work.
  class BaseController < TokenGatedController
    include UpstreamIsolation

    # The shape of a Contentful entry id. Each other value in an `:id` segment can match no true
    # entry, and the origin rate limit does not apply to /widgets/*. Thus an id in a path with no
    # check is the one way left to make many cache entries. Keep this check before each operation
    # that uses an id.
    CONTENTFUL_ID_FORMAT = /\A[A-Za-z0-9_-]{1,64}\z/

    private

    # The timezone of a location, or the default of the configuration. A geocode that fails gives
    # the default and never a 500.
    # @return [String] An IANA timezone id.
    def time_zone_of(location)
      safely("GoogleMaps") { TimeZoneResolver.call(location.latitude, location.longitude) } || TimeZoneResolver.default
    end

    # The planned workouts of today, from TrainerRoad, or from the Intervals.icu calendar when
    # TrainerRoad has none. A source that fails counts as a source with no workouts.
    # @param time_zone [String] An IANA timezone id.
    # @return [Array<Hash>, nil] Nil when no TrainerRoad calendar is connected. Refer to
    #   WorkoutsHelper#workout_scheduled?.
    def planned_workouts(time_zone)
      workouts = safely("TrainerRoad", fallback: []) { TrainerRoad.new(time_zone).workouts }
      return workouts if workouts.nil? || workouts.any?

      today = Time.current.in_time_zone(time_zone).to_date
      safely("Intervals.icu", fallback: []) { Intervals.new.scheduled_workouts(today) }
    end

    # @return [String, nil] The `:id` parameter when it has the shape of a Contentful entry id, or
    #   nil.
    def contentful_id_param
      id = params[:id].to_s
      id if id.match?(CONTENTFUL_ID_FORMAT)
    end
  end
end
