# The data of a share card, from one Intervals.icu activity: the default title and subtitle, the stats,
# the charts, and the route. ShareCardJob makes it one time, and each render then reads it from Redis.
#
# ⚠️ It reads nothing from Strava. The location comes from the Location custom field of
# Intervals.icu, where ZwiftRouteJob writes the Zwift route.
class ShareCardData
  include UpstreamIsolation

  SPORTS = [ "Cycling", "Running", "Swimming", *ShareCardErg::SPORTS ].freeze

  STREAMS = %w[time watts heartrate velocity_smooth cadence altitude latlng].freeze

  # What an app puts before the name of a workout or of a route. ⚠️ "TrainerRoad: " stays: the name of its
  # workout, for example "Gabriel", tells nothing without it.
  APP_PREFIX = /\A(?:(?:Zwift|Rouvy) - )?(?:(?:Stride|Intervals[. ]icu|MySwimPro)?: )?/

  # The activity has a type that no card supports, or no time.
  class Unsupported < StandardError; end

  # @param planned_workout [ActivityDescription::PlannedWorkout, nil]
  def initialize(intervals: Intervals.new, planned_workout: nil)
    @intervals = intervals
    @planned_workout = planned_workout || ActivityDescription::PlannedWorkout.new(
      intervals: intervals, trainer_road: -> { TrainerRoad.new(Location.new.time_zone) }
    )
  end

  # @return [Boolean] True for an activity that a card supports. Intervals.icu gives no data of an
  #   activity that came from Strava only, and it says so in `_note`.
  def self.supported?(activity)
    SPORTS.include?(sport(activity)) && !activity.key?(:_note)
  end

  # @return [String] The sport of the card. It is one of SPORTS for an activity that a card supports.
  def self.sport(activity) = ShareCardErg.sport(activity) || ActivityMatcher.normalize_type(activity[:type])

  # @return [String] The name of the activity with no prefix of an app and with the typography of the
  #   site, or readable words for a name of the Concept2 logbook.
  def self.title(activity)
    ShareCardErg.title(activity) ||
      Typography.apply(ActivityDescription::Composer.clean_name(activity[:name].to_s.sub(APP_PREFIX, "").squish))
  end

  # @return [Boolean] True for an activity in Zwift. A Zwift file that came through a different service
  #   has a different source.
  def self.zwift?(activity)
    ActivityDescription::Generator.zwift?(activity) || ShareCardSubtitle.app(activity) == "Zwift"
  end

  # The route of an activity, and the map that can show it.
  # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
  # @param streams [Array<Hash>] Its `latlng` and `time` streams.
  # @return [Array(Array, ZwiftWorld, Array)] The route to draw, its Zwift world or nil, and the full
  #   track. ⚠️ The coordinates of a Zwift world that has no map here are in an ocean, thus no other map
  #   can show them, and the route is then empty.
  def self.route(activity, streams)
    track = ShareCardRoute.build(streams)
    return [ track, nil, track ] if track.empty? || !zwift?(activity)

    world = ZwiftWorld.at(*track.first.first(2))
    return [ [], nil, track ] if world.nil?

    track = world.align(track) if sport(activity) == "Running"
    [ track, world, track ]
  end

  # @param activity_id [String] The Intervals.icu activity id.
  # @return [Hash] JSON-serializable, with string keys. "planned" is the description of the planned
  #   workout, for ShareCardJob to summarize, or nil.
  # @raise [Unsupported]
  # @raise [ApplicationService::HttpError] If Intervals.icu does not give the activity.
  def build(activity_id)
    activity = @intervals.activity!(activity_id)
    raise Unsupported, "activity #{activity_id} is a #{activity[:type]}" unless self.class.supported?(activity)

    sport = self.class.sport(activity)
    unit = @intervals.distance_unit
    streams = Array(@intervals.activity_streams(activity_id, types: STREAMS))
    series = streams.to_h { |stream| [ stream[:type], stream[:data] ] }
    if ShareCardErg::SPORTS.include?(sport)
      series = ShareCardErg.clean(series, activity)
      activity = activity.merge(icu_average_watts: activity[:icu_average_watts] || ShareCardErg.average_watts(series))
    end
    zwift = self.class.zwift?(activity)
    route, world, track = self.class.route(activity, streams)
    planned = @planned_workout.find(activity)
    title = self.class.title(activity)

    {
      "id" => activity_id,
      "sport" => sport,
      "unit" => unit.to_s,
      "date" => ActivityMatcher.local_date(activity)&.iso8601,
      "start_time" => start_time(activity),
      "title" => title,
      "subtitle" => ShareCardSubtitle.build(activity, location: location(activity, title: title, zwift: zwift, world: world, route: track), times: series["time"]),
      "workout" => workout?(activity, sport, planned),
      "planned" => (planned[:description].presence if planned && @planned_workout.completed?(activity, planned)),
      "stats" => ShareCardStats.build(activity, sport: sport, unit: unit),
      "charts" => ShareCardCharts.build(series, sport: sport, pool_length: activity[:pool_length]),
      "duration" => series["time"]&.last.to_i,
      "route" => route,
      "world" => world&.name
    }
  end

  private

  # A race is never a workout.
  def workout?(activity, sport, planned)
    sport == "Cycling" && !activity[:race] && (planned.present? || activity[:name].to_s.include?("TrainerRoad"))
  end

  # @return [String, nil] The local time of the start, for example "7:05 AM".
  def start_time(activity)
    # ⚠️ The value is already in the time of the athlete and has no zone. The "Z" stops a conversion.
    Time.iso8601("#{activity[:start_date_local].to_s[0, 19]}Z").strftime("%-I:%M %p")
  rescue ArgumentError
    nil
  end

  # The Location field of the activity. Without it, the Zwift world or the place of the start.
  # @return [String, nil]
  def location(activity, title:, zwift:, world:, route:)
    line = activity[:Location].presence
    # When the title already has the Zwift route, the world alone is sufficient. The name of a route
    # can also contain " in ", thus the world is after the last one.
    return world&.name || line&.rpartition(" in ")&.last if zwift && (line.nil? || title.include?(Typography.apply(line)))
    return line if line
    return if route.empty?

    label = safely("Google Maps", context: "share card location") { LocationContext.new(*route.first.first(2)).label }
    # ⚠️ The label is never blank. Without a location, it is a text that is not correct here.
    label unless label == LocationContext::DEFAULT_LABEL
  end
end
