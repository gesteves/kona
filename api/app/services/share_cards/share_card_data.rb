# The data of a share card, from one Intervals.icu activity: the default title and subtitle, the stats,
# the charts, and the route. ShareCardJob makes it one time, and each render then reads it from Redis.
#
# ⚠️ It reads nothing from Strava. The Zwift route comes from the Location custom field that
# ZwiftRouteJob writes to Intervals.icu.
class ShareCardData
  include UpstreamIsolation

  SPORTS = %w[Cycling Running Swimming].freeze

  STREAMS = %w[time watts heartrate velocity_smooth cadence altitude latlng].freeze

  # What Zwift puts before the name of a workout or of a route. ⚠️ "TrainerRoad: " stays, because the
  # owner wants it on the card.
  ZWIFT_PREFIX = /\AZwift - (?:Stride: )?/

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
    SPORTS.include?(ActivityMatcher.normalize_type(activity[:type])) && !activity.key?(:_note)
  end

  # @return [String] The name of the activity with no Zwift prefix.
  def self.title(activity)
    ActivityDescription::Composer.clean_name(activity[:name].to_s.sub(ZWIFT_PREFIX, "").squish).to_s
  end

  # @param activity_id [String] The Intervals.icu activity id.
  # @return [Hash] JSON-serializable, with string keys. "planned" is the description of the planned
  #   workout, for ShareCardJob to summarize, or nil.
  # @raise [Unsupported]
  # @raise [ApplicationService::HttpError] If Intervals.icu does not give the activity.
  def build(activity_id)
    activity = @intervals.activity!(activity_id)
    raise Unsupported, "activity #{activity_id} is a #{activity[:type]}" unless self.class.supported?(activity)

    sport = ActivityMatcher.normalize_type(activity[:type])
    unit = @intervals.distance_unit
    streams = Array(@intervals.activity_streams(activity_id, types: STREAMS))
    series = streams.to_h { |stream| [ stream[:type], stream[:data] ] }
    zwift = ActivityDescription::Generator.zwift?(activity)
    route = ShareCardRoute.build(streams)
    world = ZwiftWorld.at(*route.first.first(2)) if zwift && route.any?
    planned = @planned_workout.find(activity)
    title = self.class.title(activity)

    {
      "id" => activity_id,
      "sport" => sport,
      "unit" => unit.to_s,
      "date" => ActivityMatcher.local_date(activity)&.iso8601,
      "title" => title,
      "subtitle" => subtitle(activity, title: title, zwift: zwift, world: world, route: route).to_s,
      "workout" => workout?(activity, sport, planned),
      "planned" => (planned[:description].presence if planned && @planned_workout.completed?(activity, planned)),
      "stats" => ShareCardStats.build(activity, sport: sport, unit: unit),
      "charts" => ShareCardCharts.build(series, sport: sport, pool_length: activity[:pool_length]),
      "duration" => series["time"]&.last.to_i,
      # ⚠️ The coordinates of a Zwift world that has no map here are in an ocean, thus no other map
      # can show them.
      "route" => zwift && world.nil? ? [] : route,
      "world" => world&.name
    }
  end

  private

  # A race is never a workout.
  def workout?(activity, sport, planned)
    sport == "Cycling" && !activity[:race] && (planned.present? || activity[:name].to_s.include?("TrainerRoad"))
  end

  # The subtitle for an activity with no workout summary: the Zwift route, the Zwift world, or the
  # location of the start.
  # @return [String, nil]
  def subtitle(activity, title:, zwift:, world:, route:)
    if zwift
      line = activity[:Location].presence
      return line if line && !title.include?(line)

      # The name of a route can also contain " in ", thus the world is after the last one.
      place = world&.name || line&.rpartition(" in ")&.last
      return place && "#{place}, Zwift"
    end
    return if route.empty?

    label = safely("Google Maps", context: "share card location") { LocationContext.new(*route.first.first(2)).label }
    # ⚠️ The label is never blank. Without a location, it is a text that is not correct here.
    label unless label == LocationContext::DEFAULT_LABEL
  end
end
