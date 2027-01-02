# The default subtitle of a share card with no workout summary, for example
# "Run · Portland, Oregon", "Pool swim · 25 yd", or "Indoor ride · Zwift · Volcano Flat in Watopia".
# These are functions with no I/O.
module ShareCardSubtitle
  SEPARATOR = " · ".freeze

  # The name of each standard type of ActivityMatcher on a card. A type that is not here has no name.
  SPORTS = {
    "Cycling" => "Ride", "Running" => "Run", "Rowing" => "Row",
    "Skiing" => "Ski", "Hiking" => "Hike", "Strength" => "Strength"
  }.freeze

  # ⚠️ Swimming is not here on purpose: Intervals.icu also sets `trainer` on a swim in a pool, and
  # .swim gives its name.
  INDOOR_SPORTS = %w[Cycling Running Rowing].freeze

  # The apps that the name of the device shows.
  APPS = %w[Zwift Rouvy Peloton].freeze

  METERS_PER_YARD = 0.9144

  module_function

  # @param activity [Hash] The raw Intervals.icu activity.
  # @param location [String, nil] The place, or the route and the world.
  # @param times [Array<Integer>, nil] The time stream, for the intervals of a session on an erg.
  # @return [String] Blank when the sport and the location are not known.
  def build(activity, location:, times: nil)
    session = ShareCardErg.description(activity, times: times)
    return [ session, location ].compact_blank.join(SEPARATOR) if session

    type = ActivityMatcher.normalize_type(activity[:type])
    return [ *swim(activity), location ].compact_blank.join(SEPARATOR) if type == "Swimming"

    sport = SPORTS[type] || ShareCardErg.sport(activity)
    indoor = indoor?(activity, type)

    [ (indoor ? "Indoor #{sport.downcase}" : sport), (app(activity) if indoor), location ].compact_blank.join(SEPARATOR)
  end

  # A swim is in a pool when it has a pool length or is indoor. Each other swim is in open water: a race
  # often has the type "Swim" and not "OpenWaterSwim".
  # @return [Array<String, nil>] The name of the swim, and the length of its pool.
  def swim(activity)
    pool = activity[:type] != "OpenWaterSwim" && (activity[:pool_length].present? || activity[:trainer] == true)
    pool ? [ "Pool swim", pool_length(activity) ] : [ "Open water swim" ]
  end

  # The length of the pool, in the unit that gives the value nearest to a whole number. Intervals.icu
  # gives meters for each pool, thus a pool of 25 yards is 22.86.
  # @return [String, nil] For example "25 yd" or "50 m". Nil for a pool with no length, such as an
  #   Endless Pool, where the value is 0.
  def pool_length(activity)
    meters = activity[:pool_length].to_f
    return unless meters.positive?

    value, unit = [ [ meters, "m" ], [ meters / METERS_PER_YARD, "yd" ] ].min_by { |length, _| (length - length.round).abs }
    "#{value.round} #{unit}"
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
