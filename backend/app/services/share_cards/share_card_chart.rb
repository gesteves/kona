# One chart of a share card, as SVG. ShareCardCharts makes its data.
#
# Each axis has three labels with round values: at the top, in the middle, and at the bottom.
#
# Power, speed, and cadence start at zero, thus a red light or a break on the trainer is a dip to the
# baseline. The heart rate, the elevation, and the pace start at a round value, because zero would make
# them flat.
class ShareCardChart
  # The space of the axis at the right of a chart.
  AXIS_WIDTH = 90

  # The steps between two labels of an axis. The second list is for a pace, in seconds.
  STEPS = [ 10, 15, 20, 25, 30, 40, 50, 60, 75, 80, 100, 125, 150, 200, 250, 300, 400, 500, 750, 1000, 1500, 2000, 2500, 3000, 4000, 5000 ].freeze
  PACE_STEPS = [ 15, 30, 45, 60, 90, 120, 150, 180, 240, 300, 600, 900, 1800 ].freeze
  # The first label is a multiple of the first of these that divides the step.
  ROUND = [ 100, 50, 25, 10, 5 ].freeze
  PACE_ROUND = [ 30, 15 ].freeze

  # The share of the line of a pace that can be slower than the axis, and the slowest pace of the axis as
  # a multiple of the median. Without them, the first steps of a run would make the full line flat.
  SLOW_SHARE = 0.1
  MAX_SLOW = 2

  LINE_WIDTH = 5
  # The kinds that start at a round value, and not at zero.
  FLOATING = %w[heart_rate elevation].freeze

  # The narrowest bar of a swim.
  MIN_BAR = 6

  # @param chart [Hash] One chart of ShareCardCharts.
  # @param pace [Hash] The unit of a pace, from ShareCardStats.pace_unit.
  # @param duration [Integer] The seconds of the time axis.
  # @param sport [String] The cadence of a run is in steps, and that of an erg is in strokes.
  # @param imperial [Boolean]
  # @param theme [ShareCardTheme]
  def initialize(chart, pace:, duration:, sport: "Cycling", imperial: false, theme: ShareCardTheme::LIGHT)
    @theme = theme
    @kind = chart["kind"]
    @pace = pace
    @duration = duration.to_f
    @sport = sport
    @imperial = imperial
    @sets = chart["sets"]
    # The data has speeds, and a stop has no pace.
    @values = if @sets then @sets.map { |_, _, speed| pace_of(speed) }
    elsif @kind == "pace" then chart["values"].map { |speed| speed && pace_of(speed) }
    else chart["values"].map { |value| value && value * factor }
    end
  end

  # @return [String] The title of the chart.
  def label
    case @kind
    when "power" then "Power (W)"
    when "heart_rate" then "Heart rate (bpm)"
    when "speed" then "Speed (#{@imperial ? 'mph' : 'km/h'})"
    when "cadence" then cadence_label
    when "elevation" then "Elevation (#{@imperial ? 'ft' : 'm'})"
    else "Pace (min/#{@pace[:name]})"
    end
  end

  # @param x [Integer] The left of the chart.
  # @param y [Integer] The top of the plot, below its title.
  # @param width [Integer] The width of the plot, with no axis.
  # @param height [Integer] The height of the plot.
  # @return [String] The gridlines, their labels, and the marks.
  def svg(x:, y:, width:, height:)
    @x, @y, @width, @height = x, y, width, height
    set_scale
    [ *grid.map { |value, text| gridline(value, text) }, *(@sets ? bars : lines) ].join
  end

  private

  def cadence_label
    return "Stroke rate (spm)" if ShareCardErg::SPORTS.include?(@sport)

    "Cadence (#{@sport == 'Running' ? 'spm' : 'rpm'})"
  end

  # @return [Float] Changes the stored unit into the unit of the axis.
  def factor
    case @kind
    when "speed" then @imperial ? 3600 / ShareCardStats::METERS_PER_MILE : 3.6
    when "elevation" then @imperial ? ShareCardStats::FEET_PER_METER : 1.0
    else 1.0
    end
  end

  def color = @kind == "heart_rate" ? @theme.accent : @theme.line

  # @param speed [Float] Meters for each second.
  # @return [Float] The seconds of one unit of the pace. It is infinite for a stop.
  def pace_of(speed) = speed.positive? ? @pace[:meters] / speed : Float::INFINITY

  def pace? = @sets.present? || @kind == "pace"

  # Sets the lowest value of the axis, and the step between two of its three labels. For a pace, the
  # lowest value is the fastest one.
  def set_scale
    values = @values.compact
    if pace?
      fit(values.min, slowest(values), PACE_STEPS, PACE_ROUND)
    elsif FLOATING.include?(@kind)
      fit(*values.minmax, STEPS, ROUND)
    else
      fit(0, values.max, STEPS, ROUND)
    end
  end

  # Selects the smallest step that has all the values between the first label and the third one.
  def fit(least, most, steps, round)
    @step = steps.find do |step|
      unit = round.find { |candidate| (step % candidate).zero? }
      @low = (least / unit).floor * unit
      @low + 2 * step >= most
    end || steps.last
  end

  # @return [Float] The slowest pace that the axis must show. Each set of a swim is a bar, thus it needs a
  #   clear height.
  def slowest(paces)
    return paces.max + 5 if @sets

    moving = paces.select(&:finite?).sort
    return paces.min if moving.empty?

    [ moving[((moving.size - 1) * (1 - SLOW_SHARE)).round], moving[moving.size / 2] * MAX_SLOW ].min
  end

  # @return [Float] The vertical position of a value. A faster pace is higher, and a pace that is slower than
  #   the axis is on the baseline.
  def position(value)
    share = ((value - @low) / (2.0 * @step)).clamp(0, 1)
    pace? ? @y + share * @height : @y + @height - share * @height
  end

  # @return [Array<Array(Integer, String)>] Each gridline and its label.
  def grid
    [ @low, @low + @step, @low + 2 * @step ].map { |value| [ value, pace? ? ShareCardStats.clock(value) : value.to_s ] }
  end

  def gridline(value, text)
    y = position(value).round
    baseline = y >= @y + @height
    %(<line x1="#{@x}" x2="#{@x + @width}" y1="#{y}" y2="#{y}" stroke="#{baseline ? @theme.baseline : @theme.grid}" stroke-width="2"/>) +
      %(<text x="#{@x + @width + AXIS_WIDTH}" y="#{y + 10}" text-anchor="end" class="label">#{text}</text>)
  end

  # One line for each part of the activity with data, with a light fill to the baseline.
  def lines
    bottom = @y + @height
    parts = @values.each_with_index.chunk_while { |(a, _), (b, _)| a.nil? == b.nil? }.reject { |part| part.first[0].nil? }
    parts.map do |part|
      points = part.map { |value, index| [ (@x + index.to_f / (@values.size - 1) * @width).round(1), position(value).round(1) ] }
      path = points.map { |point| point.join(",") }.join(" L")
      %(<path d="M#{points.first[0]},#{bottom} L#{path} L#{points.last[0]},#{bottom}Z" fill="#{color}" fill-opacity="#{@theme.fill}"/>) +
        %(<path d="M#{path}" fill="none" stroke="#{color}" stroke-width="#{LINE_WIDTH}" stroke-linejoin="round" stroke-linecap="round"/>)
    end
  end

  # One bar for each set of a pool swim. Its width is the time of the set.
  def bars
    bottom = @y + @height
    @sets.zip(@values).map do |(from, to), pace|
      left = @x + from / @duration * @width
      width = [ (to - from) / @duration * @width, MIN_BAR ].max
      radius = [ LINE_WIDTH, width / 2 ].min
      %(<path d="M#{left.round(1)},#{bottom} V#{(position(pace) + radius).round(1)} q0,#{-radius} #{radius},#{-radius} ) +
        %(h#{(width - 2 * radius).round(1)} q#{radius},0 #{radius},#{radius} V#{bottom}Z" fill="#{color}"/>)
    end
  end
end
