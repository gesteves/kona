# The data of a course map, from one Intervals.icu activity: its route, and the facts of its alt text.
# CourseMapJob makes it one time, and each render then reads it from Redis.
class CourseMapData
  STREAMS = %w[time latlng].freeze

  # Intervals.icu did not give the GPS data that the activity has.
  class NoStreams < StandardError; end

  def initialize(intervals: Intervals.new)
    @intervals = intervals
  end

  # @param activity_id [String] The Intervals.icu activity id.
  # @return [Hash] JSON-serializable, with string keys. "zwift_without_map" is true for a Zwift world that
  #   has no map here, and "route" is then empty.
  # @raise [ShareCardData::Unsupported]
  # @raise [NoStreams]
  # @raise [ApplicationService::HttpError] If Intervals.icu does not give the activity.
  def build(activity_id)
    activity = @intervals.activity!(activity_id)
    raise ShareCardData::Unsupported, "activity #{activity_id} is a #{activity[:type]}" unless ShareCardData.supported?(activity)

    streams = @intervals.activity_streams(activity_id, types: STREAMS)
    raise NoStreams, "no streams for activity #{activity_id}" if streams.nil?

    unit = @intervals.distance_unit
    sport = ShareCardData.sport(activity)
    route, world, track = ShareCardData.route(activity, streams)

    {
      "id" => activity_id,
      "sport" => sport,
      "unit" => unit.to_s,
      "date" => ActivityMatcher.local_date(activity)&.iso8601,
      "title" => ShareCardData.title(activity),
      "distance" => ShareCardStats.build(activity, sport: sport, unit: unit)["distance"],
      "route" => route,
      "world" => world&.name,
      "zwift_without_map" => route.empty? && track.any?
    }
  end
end
