# The stats of a share card: each one that the activity has, with the words and the numbers ready to
# draw, and the four that go on the card. These are functions with no I/O.
module ShareCardStats
  COUNT = 4

  METERS_PER_MILE = 1609.344
  METERS_PER_YARD = 0.9144
  FEET_PER_METER = 3.28084

  # Each stat, in its order on a card.
  KEYS = %w[time distance speed climbing pace power normalized_power intensity load heart_rate cadence calories].freeze

  # The stats that a card starts with, by the kind of activity. The card gets the first COUNT that the
  # activity has, thus the ones at the end replace a stat that is absent, for example the power of a
  # ride with no power meter.
  DEFAULTS = {
    workout: %w[time power intensity load heart_rate distance],
    "Cycling" => %w[time distance climbing power heart_rate],
    "Running" => %w[time distance climbing pace heart_rate],
    "Swimming" => %w[time distance pace heart_rate],
    ShareCardErg::ROW => %w[time distance pace heart_rate],
    ShareCardErg::SKI => %w[time distance pace heart_rate]
  }.freeze

  # A device can lose the moving time. Below this share of the elapsed time, it is not correct.
  MIN_MOVING_SHARE = 0.25

  module_function

  # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
  # @param unit [Symbol] :metric or :imperial.
  # @return [Hash{String => Array(String, String)}] The value and the unit of each stat. The unit is
  #   nil for a value with none, and a stat that the activity does not have is absent.
  def build(activity, sport:, unit:)
    seconds = seconds(activity)
    meters = activity[:distance].to_f
    imperial = unit.to_sym == :imperial
    pace = pace_unit(sport, imperial)

    {
      "time" => ([ clock(seconds), nil ] if seconds.positive?),
      "distance" => (distance(meters, sport, imperial) if meters.positive?),
      "speed" => (speed(meters / seconds, imperial) if sport == "Cycling" && meters.positive? && seconds.positive?),
      "climbing" => (climbing(activity[:total_elevation_gain], imperial) if %w[Cycling Running].include?(sport)),
      "pace" => ([ clock((seconds / meters * pace[:meters]).round), "/#{pace[:name]}" ] if sport != "Cycling" && meters.positive? && seconds.positive?),
      "power" => rounded(activity[:icu_average_watts], "W"),
      "normalized_power" => rounded(activity[:icu_weighted_avg_watts], "W"),
      "intensity" => ([ format("%.2f", activity[:icu_intensity] / 100.0), nil ] if activity[:icu_intensity].to_f.positive?),
      "load" => rounded(activity[:icu_training_load], nil),
      "heart_rate" => rounded(activity[:average_heartrate], "bpm"),
      "cadence" => cadence(activity[:average_cadence], sport),
      "calories" => rounded(activity[:calories], "kcal")
    }.compact
  end

  # @param stats [Hash] From .build.
  # @param workout [Boolean] True for a ride that is a workout.
  # @return [Array<String>] The keys of the stats that a card starts with, in the order of KEYS.
  def defaults(stats, sport:, workout:)
    first = DEFAULTS.fetch(workout && sport == "Cycling" ? :workout : sport).select { |key| stats.key?(key) }.first(COUNT)
    KEYS & first
  end

  # The distance that one pace is for.
  # @return [Hash] `{ meters:, name: }`.
  def pace_unit(sport, imperial)
    if sport == "Swimming"
      imperial ? { meters: 100 * METERS_PER_YARD, name: "100yd" } : { meters: 100.0, name: "100m" }
    elsif ShareCardErg::SPORTS.include?(sport)
      # ⚠️ The monitor of an erg always shows meters.
      { meters: 500.0, name: "500m" }
    else
      imperial ? { meters: METERS_PER_MILE, name: "mi" } : { meters: 1000.0, name: "km" }
    end
  end

  # @param seconds [Integer]
  # @return [String] For example "42:32" or "2:00:48".
  def clock(seconds)
    seconds = seconds.to_i
    return format("%d:%02d", seconds / 60, seconds % 60) if seconds < 3600

    format("%d:%02d:%02d", seconds / 3600, seconds % 3600 / 60, seconds % 60)
  end

  # @return [Integer] The moving time, or the elapsed time when the moving time is not possible.
  def seconds(activity)
    moving = activity[:moving_time].to_i
    elapsed = activity[:elapsed_time].to_i
    moving < elapsed * MIN_MOVING_SHARE ? elapsed : moving
  end

  def distance(meters, sport, imperial)
    return [ delimited(meters), "m" ] if ShareCardErg::SPORTS.include?(sport)

    if sport == "Swimming"
      return [ delimited(meters / METERS_PER_YARD), "yd" ] if imperial

      [ delimited(meters), "m" ]
    else
      imperial ? [ format("%.1f", meters / METERS_PER_MILE), "mi" ] : [ format("%.1f", meters / 1000), "km" ]
    end
  end

  def climbing(meters, imperial)
    return if meters.nil?

    imperial ? [ delimited(meters * FEET_PER_METER), "ft" ] : [ delimited(meters), "m" ]
  end

  # @param meters_per_second [Float]
  def speed(meters_per_second, imperial)
    imperial ? [ format("%.1f", meters_per_second * 3600 / METERS_PER_MILE), "mph" ] : [ format("%.1f", meters_per_second * 3.6), "km/h" ]
  end

  # Intervals.icu counts one foot only in a run.
  def cadence(value, sport)
    case sport
    when "Cycling" then rounded(value, "rpm")
    when "Running" then rounded(value && value * ShareCardCharts::STEPS_PER_CADENCE, "spm")
    when *ShareCardErg::SPORTS then rounded(value, "spm")
    end
  end

  # @return [Array(String, String), nil] Nil for a value that is absent or zero.
  def rounded(value, unit) = value.to_f.positive? ? [ delimited(value), unit ] : nil

  def delimited(number) = ActiveSupport::NumberHelper.number_to_delimited(number.round)

  private_class_method :distance, :climbing, :speed, :cadence, :rounded, :delimited
end
