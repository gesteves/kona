# The sessions on a rowing machine or a ski machine: the sport, and the words for the names that the
# Concept2 logbook gives them. These are functions with no I/O.
#
# The logbook names a session after its work: "15:07 row", "5x500m/1:00r row", or, when the owner set
# each interval alone, "v3:00/2:00r...6 row". ⚠️ The last form has only the FIRST interval and the number
# of intervals, thus the others can be different.
#
# The words follow the style of app/prompts/planned-summary.md, because the subtitle of a ride or of a run
# comes from that prompt.
module ShareCardErg
  ROW = "RowErg".freeze
  SKI = "SkiErg".freeze
  SPORTS = [ ROW, SKI ].freeze

  # The words of each sport in a sentence.
  NOUNS = { ROW => "row", SKI => "ski" }.freeze

  LOGBOOK = "CONCEPT2".freeze

  WORK = /(?:\d+:)?\d*:\d\d|\d[\d,]*m|\d+ ?cal/
  REST = /(?<rest>\d*:\d\d)r/
  NAME = %r{\A(?:v(?<first>#{WORK})/#{REST}\.{3}(?<varied>\d+)|(?<count>\d+)x(?<work>#{WORK})/#{REST}|(?<single>#{WORK}))\s+(?:row|rowerg|ski|skierg)\z}i

  # The seconds that a time of the logbook can differ from the time of the recording.
  TOLERANCE = 10
  # The recording ends some seconds from the end of an interval.
  ROUNDING = 5

  # The watts of a Concept2 monitor are this number multiplied by the cube of the speed in m/s.
  WATTS_PER_CUBED_SPEED = 2.8

  # A stroke rate that is this many times the median of the near strokes is an error of the monitor.
  MAX_SPIKE = 1.25

  module_function

  # @param activity [Hash] The raw Intervals.icu activity.
  # @return [String, nil] ROW or SKI, or nil for each other activity, which includes a row on the water.
  def sport(activity)
    case activity[:type]
    when "VirtualSki" then SKI
    when "VirtualRow" then ROW
    when "Rowing" then ROW if activity[:trainer] == true || logbook?(activity)
    end
  end

  # @return [String, nil] The title in place of a name of the logbook, or nil for each other name.
  def title(activity)
    return unless (sport = sport(activity)) && (name = parse(activity))

    name[:single] ? sport : "#{sport} Intervals"
  end

  # @param times [Array<Integer>, nil] The time stream, which shows the intervals that are different.
  # @return [String, nil] For example "15-min row" or "6×3-min intervals with 2-min recoveries". Nil when
  #   the name is not from the logbook.
  def description(activity, times: nil)
    return unless (sport = sport(activity)) && (name = parse(activity))
    return single(name[:single], NOUNS.fetch(sport)) if name[:single]

    "#{intervals(activity, name, times)} with #{duration(seconds(name[:rest]))} recoveries"
  end

  # Corrects the streams of a session. ⚠️ The monitor writes a speed that is too high at the end of an
  # interval, and its power is correct there. Thus the speed comes from the power, with the formula of
  # Concept2.
  # @param series [Hash{String => Array}] The data of each stream, by its type.
  # @return [Hash{String => Array}]
  def clean(series, activity)
    result = series.dup
    result["cadence"] = despike(series["cadence"]) if series["cadence"]
    if logbook?(activity) && series["watts"]&.any? { |watts| watts.to_f.positive? }
      result["velocity_smooth"] = series["watts"].map { |watts| watts && Math.cbrt([ watts, 0 ].max / WATTS_PER_CUBED_SPEED) }
    end
    fill(result)
  end

  # The logbook gives no average power.
  # @return [Float, nil] The mean of the power for each second of the recording, with no pause.
  def average_watts(series)
    times, watts = series.values_at("time", "watts")
    return if times.blank? || watts.blank?

    total = seconds = 0
    times.each_cons(2).with_index(1) do |(from, to), index|
      next if watts[index].nil? || to - from > ShareCardCharts::PAUSE_SECONDS

      total += watts[index] * (to - from)
      seconds += to - from
    end
    total / seconds.to_f if seconds.positive?
  end

  def logbook?(activity) = activity[:source] == LOGBOOK

  def parse(activity) = NAME.match(activity[:name].to_s.strip)

  # @return [Boolean] True when intervals that are all the same as the first one take the full time. The
  #   last rest can be absent.
  def equal?(activity, name, count)
    return false unless name[:first].include?(":")

    work, rest = seconds(name[:first]), seconds(name[:rest])
    [ count * (work + rest), count * (work + rest) - rest ].any? { |total| (total - activity[:elapsed_time].to_i).abs <= TOLERANCE }
  end

  # @return [String] For example "6×3-min intervals", "1-2-3-min intervals", or "5 intervals".
  def intervals(activity, name, times)
    return "#{name[:count]}×#{work(name[:work])} intervals" if name[:count]

    count = name[:varied].to_i
    return "#{count}×#{work(name[:first])} intervals" if equal?(activity, name, count)

    lengths = lengths(times, count, seconds(name[:rest]))
    lengths ? "#{list(lengths)} intervals" : "#{count} intervals"
  end

  # Reads the intervals from the pauses of the recording, one for each rest.
  # @return [Array<Integer>, nil] The seconds of each interval, or nil when the pauses are not the rests.
  def lengths(times, count, rest)
    return if times.blank?

    parts = times.slice_when { |a, b| (b - a - rest).abs <= TOLERANCE }.to_a
    return unless parts.size == count

    parts.map { |part| ((part.last - part.first) / ROUNDING.to_f).round * ROUNDING }
  end

  # @return [String] For example "1-2-3-min", or "60-90-sec" when an interval is not in full minutes.
  def list(lengths)
    return "#{lengths.map { |length| length / 60 }.join('-')}-min" if lengths.all? { |length| (length % 60).zero? }

    "#{lengths.join('-')}-sec"
  end

  # @return [String] For example "15-min row" or "2,000-m row".
  def single(work, noun)
    return "#{work(work)} #{noun}" unless work.include?(":") && seconds(work) >= 60

    "#{(seconds(work) / 60.0).round}-min #{noun}"
  end

  # @return [String] For example "3-min", "500-m", or "20-cal".
  def work(text)
    return duration(seconds(text)) if text.include?(":")

    number, unit = text.delete(", ").match(/(\d+)(\D+)/).captures
    "#{ActiveSupport::NumberHelper.number_to_delimited(number)}-#{unit.downcase}"
  end

  # @return [String] For example "3-min", "90-sec", or "2:30".
  def duration(seconds)
    return "#{seconds / 60}-min" if (seconds % 60).zero?

    seconds < 120 ? "#{seconds}-sec" : ShareCardStats.clock(seconds)
  end

  # @param text [String] For example "3:00", ":30", or "1:00:00".
  def seconds(text) = text.split(":").reduce(0) { |total, part| total * 60 + part.to_i }

  # Adds each second between two samples. The monitor writes one sample for each stroke, and the chart
  # of a short session would have a gap between two strokes. A pause of the recording stays.
  def fill(series)
    times = series["time"]
    return series if times.blank?

    # The index of the sample before each second, and the share of the way to the next one.
    points = times.each_cons(2).with_index.flat_map do |(from, to), index|
      steps = to - from > ShareCardCharts::PAUSE_SECONDS ? 1 : to - from
      Array.new(steps) { |step| [ index, step.fdiv(to - from) ] }
    end
    points << [ times.size - 1, 0.0 ]
    series.transform_values { |data| points.map { |index, share| between(data, index, share) } }
  end

  def between(data, index, share)
    from = data[index]
    return from if share.zero?

    to = data[index + 1]
    value = from + (to - from) * share if from && to
    from.is_a?(Integer) ? value&.round : value
  end

  def despike(data)
    data.each_with_index.map do |value, index|
      near = data[[ index - 2, 0 ].max..index + 2].compact.sort
      value && value > near[near.size / 2] * MAX_SPIKE ? near[near.size / 2] : value
    end
  end

  private_class_method :logbook?, :parse, :intervals, :equal?, :lengths, :list, :single, :work, :duration, :seconds, :fill, :between, :despike
end
