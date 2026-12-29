# The chart data of a share card, from the streams of an activity. A long activity has more than
# 10,000 samples, thus this makes a small number of columns for each chart, and Redis and the
# renderer hold only those.
module ShareCardCharts
  # The most charts on a card.
  COUNT = 2

  # Each kind of chart, in its order on a card. "sets" is the pace of a pool swim.
  KINDS = %w[power pace sets speed heart_rate cadence elevation].freeze

  # The charts that a card starts with, after the first one that shows the effort.
  # ⚠️ The pace is first: a run can have power too, and the pace is what a runner reads.
  EFFORT = %w[pace sets power speed].freeze

  # A step of a run is one half of the cadence that Intervals.icu gives.
  STEPS_PER_CADENCE = 2

  # The columns of one line chart.
  COLUMNS = 300

  # A pause of the recording that is longer than this is a stop. In a pool, a shorter pause is a
  # turn, and it does not end a set.
  PAUSE_SECONDS = 10

  # A heart rate sensor that loses the signal writes zeros. The line continues across a loss that is
  # not longer than this, and a longer one is a gap.
  MAX_SIGNAL_LOSS = 60

  # A speed below this, in m/s, is not swimming.
  MIN_SWIM_SPEED = 0.4

  # The columns that each point of a line averages.
  SMOOTHING = { "power" => 2, "pace" => 3, "speed" => 3, "heart_rate" => 3, "cadence" => 3, "elevation" => 3 }.freeze

  module_function

  # @param streams [Hash{String => Array}] The data of each stream, by its type.
  # @param sport [String] A sport of ShareCardData::SPORTS.
  # @param pool_length [Numeric, nil] The length of the pool in meters, or nil outside a pool.
  # @return [Array<Hash>] Each chart that the activity has data for, in the order of KINDS. A line has "kind" and "values", and the pace of a
  #   pool swim has "kind" and "sets". It is empty with no time stream.
  def build(streams, sport:, pool_length: nil)
    times = streams["time"]
    return [] if times.blank? || times.last.to_i <= 0

    heart_rate = streams["heartrate"] && bridge(times, streams["heartrate"])
    speed = streams["velocity_smooth"]

    charts = [ line("power", times, streams["watts"]), line("heart_rate", times, heart_rate) ]
    charts << (sport == "Cycling" ? line("speed", times, speed) : pace(times, speed, pool_length))
    # A swim has no elevation, and its cadence is not the same measure in a pool and in open water.
    charts.push(cadence(times, streams["cadence"], sport), elevation(times, streams["altitude"])) unless sport == "Swimming"
    charts.compact.sort_by { |chart| KINDS.index(chart["kind"]) }
  end

  # @param charts [Array<Hash>] From .build.
  # @return [Array<String>] The kinds of the charts that a card starts with.
  def defaults(charts)
    kinds = charts.pluck("kind")
    [ (EFFORT & kinds).first, ("heart_rate" if kinds.include?("heart_rate")) ].compact
  end

  def cadence(times, data, sport)
    data = data&.map { |value| value && value * STEPS_PER_CADENCE } if sport == "Running"
    line("cadence", times, data)
  end

  # @return [Hash, nil] The elevation in meters. A pause does not change the elevation, thus this
  #   line has no gap. Nil when the activity is fully flat, for example on a treadmill.
  def elevation(times, data)
    return if data.blank? || data.compact.uniq.size < 2

    values = columns(times, data, window: SMOOTHING.fetch("elevation"), stops: false)
    known = values.each_index.select { |index| values[index] }
    known.each_cons(2) do |from, to|
      (from + 1...to).each { |index| values[index] = (values[from] + (values[to] - values[from]) * (index - from) / (to - from).to_f).round(3) }
    end
    { "kind" => "elevation", "values" => values }
  end

  # @return [Hash, nil] The bars of a pool swim, or a line of the SPEED for each other activity.
  def pace(times, speeds, pool_length)
    return if speeds.blank?

    sets = pool_length.to_f.positive? ? sets(times, speeds, pool_length.to_f) : []
    sets.any? ? { "kind" => "sets", "sets" => sets } : line("pace", times, speeds)
  end

  # Replaces the zeros of a heart rate, because a zero is not a heart rate.
  # @return [Array<Numeric, nil>] A straight line across a short loss of the signal, and nil in a long
  #   one.
  def bridge(times, data)
    result = data.map { |value| value if value.to_f.positive? }
    result.each_index.select { |index| result[index] }.each_cons(2) do |from, to|
      seconds = times[to] - times[from]
      next if to - from == 1 || seconds > MAX_SIGNAL_LOSS

      (from + 1...to).each { |index| result[index] = data[from] + (data[to] - data[from]) * (times[index] - times[from]) / seconds.to_f }
    end
    result
  end

  # @return [Hash, nil] Nil when the stream has no value above zero.
  def line(kind, times, data)
    return if data.blank? || data.none? { |value| value.to_f.positive? }

    { "kind" => kind, "values" => columns(times, data, window: SMOOTHING.fetch(kind), stops: kind != "heart_rate") }
  end

  # The mean of each column.
  # @param stops [Boolean] True to count a pause of the recording as zero. With false, a pause is
  #   nil, and the line has a gap there.
  # @return [Array<Float, nil>]
  def columns(times, data, window:, stops:)
    last = COLUMNS - 1
    total = times.last.to_f
    sums = Array.new(COLUMNS, 0.0)
    counts = Array.new(COLUMNS, 0)
    add = lambda do |second, value|
      column = (second / total * last).round.clamp(0, last)
      sums[column] += value
      counts[column] += 1
    end

    times.each_with_index { |second, index| add.call(second, data[index]) if data[index] }
    if stops
      times.each_cons(2) { |from, to| (from + 1...to).each { |second| add.call(second, 0) } if to - from > PAUSE_SECONDS }
    end

    raw = sums.each_index.map { |column| sums[column] / counts[column] if counts[column].positive? }
    half = window / 2
    raw.each_with_index.map do |value, column|
      next if value.nil?

      near = raw[[ column - half, 0 ].max..column + half].compact
      (near.sum / near.size).round(3)
    end
  end

  # The sets of a pool swim: the lengths with no rest between them.
  # @return [Array<Array(Float, Float, Float)>] The start and the end in seconds, and the mean speed.
  #   ⚠️ The speed is the harmonic mean, because the bar shows the mean PACE of the lengths.
  def sets(times, speeds, pool_length)
    lengths(times, speeds, pool_length).slice_when { |a, b| b[0] - a[1] > PAUSE_SECONDS }.map do |set|
      [ set.first[0].round(1), set.last[1].round(1), (set.size / set.sum { |length| 1.0 / length[2] }).round(4) ]
    end
  end

  # The lengths of a pool swim. The speed stream holds one value for each length, thus a run of one
  # value is one length, or more than one when two in a row have the same speed.
  # @return [Array<Array(Float, Float, Float)>] The start, the end, and the speed of each length.
  def lengths(times, speeds, pool_length)
    times.each_index.chunk_while { |a, b| speeds[a] == speeds[b] }.flat_map do |run|
      speed = speeds[run.first].to_f
      next [] if speed < MIN_SWIM_SPEED

      from = times[run.first]
      seconds = times[run.last] + 1 - from
      count = [ (seconds * speed / pool_length).round, 1 ].max
      Array.new(count) { |n| [ from + seconds * n / count.to_f, from + seconds * (n + 1) / count.to_f, speed ] }
    end
  end

  private_class_method :cadence, :elevation, :pace, :bridge, :line, :columns, :sets, :lengths
end
