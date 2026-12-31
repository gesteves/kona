# The default subtitle of a share card with no workout summary, for example
# "Run · Portland, Oregon" or "Indoor Ride · Zwift · Volcano Flat in Watopia".
# These are functions with no I/O.
module ShareCardSubtitle
  SEPARATOR = " · ".freeze

  # The name of each standard type of ActivityMatcher on a card. A type that is not here has no name.
  SPORTS = {
    "Cycling" => "Ride", "Running" => "Run", "Swimming" => "Swim", "Rowing" => "Row",
    "Skiing" => "Ski", "Hiking" => "Hike", "Strength" => "Strength"
  }.freeze

  # ⚠️ Swimming is not here on purpose: Intervals.icu also sets `trainer` on a swim in a pool.
  INDOOR_SPORTS = %w[Cycling Running Rowing].freeze

  # The apps that the name of the device shows.
  APPS = %w[Zwift Rouvy Peloton].freeze

  module_function

  # @param activity [Hash] The raw Intervals.icu activity.
  # @param location [String, nil] The place, or the route and the world.
  # @param times [Array<Integer>, nil] The time stream, for the intervals of a session on an erg.
  # @return [String] Blank when the sport and the location are not known.
  def build(activity, location:, times: nil)
    session = ShareCardErg.description(activity, times: times)
    return [ session, location ].compact_blank.join(SEPARATOR) if session

    type = ActivityMatcher.normalize_type(activity[:type])
    sport = SPORTS[type] || ShareCardErg.sport(activity)
    indoor = indoor?(activity, type)

    [ (indoor ? "Indoor #{sport}" : sport), (app(activity) if indoor), location ].compact_blank.join(SEPARATOR)
  end

  # @return [Boolean]
  def indoor?(activity, type)
    INDOOR_SPORTS.include?(type) && (activity[:trainer] == true || activity[:type].to_s.downcase.start_with?("virtual"))
  end

  # @return [String, nil] The name of the app that recorded the activity. A device such as a watch is
  #   not an app.
  def app(activity)
    names = activity.values_at(:source, :device_name, :oauth_client_name).join(" ").downcase
    APPS.find { |name| names.include?(name.downcase) } || activity[:oauth_client_name].presence
  end
end
