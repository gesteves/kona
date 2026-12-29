# One chart of a share card, as SVG. ShareCardCharts makes its data.
#
# Power, pace, speed, and cadence start at zero, thus a red light or a break on the trainer is a dip to
# the baseline. The heart rate and the elevation start at a round value with a label, because zero would
# make them flat.
class ShareCardChart
  # The space between two labels of the axis, and the space of the axis at the right of a chart.
  LABEL_SPACE = 34
  AXIS_WIDTH = 90

  # The steps of the axis of a value.
  STEPS = [ 5, 10, 20, 25, 50, 100, 200, 500, 1000, 2000 ].freeze
  # A chart below this height has at most three gridlines.
  SMALL_HEIGHT = 200

  LINE_WIDTH = 5
  # The smallest range of the elevation axis. Without it, a flat course looks like a climb.
  MIN_CLIMB = 20

  # The kinds that start at a round value with a label, and not at zero.
  FLOATING = %w[heart_rate elevation].freeze

  # The narrowest bar of a swim.
  MIN_BAR = 6

  # The slowest pace that gets a label. "10:00" is too wide for the axis.
  MAX_PACE_LABEL = 599

  # @param chart [Hash] One chart of ShareCardCharts.
  # @param pace [Hash] The unit of a pace, from ShareCardStats.pace_unit.
  # @param duration [Integer] The seconds of the time axis.
  # @param sport [String] The cadence of a run is in steps.
  # @param imperial [Boolean]
  # @param theme [ShareCardTheme]
  def initialize(chart, pace:, duration:, sport: "Cycling", imperial: false, theme: ShareCardTheme::LIGHT)
    @theme = theme
    @kind = chart["kind"]
    @pace = pace
    @duration = duration.to_f
    @sport = sport
    @imperial = imperial
    # ⚠️ A bar has a pace, and a line has the SPEED. The pace of a stop is infinite, thus a line of the
    # pace would leave the chart at each stop. Only the labels of that line are paces.
    @sets = chart["sets"]&.map { |from, to, speed| [ from, to, pace[:meters] / speed ] }
    @values = @sets ? @sets.map(&:last) : chart["values"].map { |value| value && value * factor }
  end

  # @return [String] The title of the chart.
  def label
    case @kind
    when "power" then "Power (W)"
    when "heart_rate" then "Heart rate (bpm)"
    when "speed" then "Speed (#{@imperial ? 'mph' : 'km/h'})"
    when "cadence" then "Cadence (#{@sport == 'Running' ? 'spm' : 'rpm'})"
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

  # @return [Float] Changes the stored unit into the unit of the axis.
  def factor
    case @kind
    when "speed" then @imperial ? 3600 / ShareCardStats::METERS_PER_MILE : 3.6
    when "elevation" then @imperial ? ShareCardStats::FEET_PER_METER : 1.0
    else 1.0
    end
  end

  def color = @kind == "heart_rate" ? @theme.accent : @theme.line

  # Sets the two ends of the axis, and its step. For the bars, @low is the fastest pace.
  def set_scale
    values = @values.compact
    most = @height < SMALL_HEIGHT ? 3 : 5
    if @sets
      # The bars stand on a round, slow pace, thus the slowest set still has a clear height.
      @low = ((values.min - 2) / 15).floor * 15.0
      @high = ((values.max + 10) / 15).ceil * 15.0
      @step = [ 15, 30, 60, 120 ].find { |step| marks(step) <= most } || 300
    elsif FLOATING.include?(@kind)
      @low, @high = values.min, values.max + 2
      @high = [ @high, @low + MIN_CLIMB ].max if @kind == "elevation"
      @step = STEPS.find { |step| marks(step, :floor).between?(2, most) } || 50
      @low = (@low / @step).floor * @step
    else
      @low, @high = 0.0, values.max * 1.02
      @step = STEPS.find { |step| marks(step).between?(2, most) } || STEPS.last
    end
  end

  # @return [Integer] The number of gridlines with a step.
  def marks(step, start = :ceil) = (@high / step).floor - (@low / step).public_send(start) + 1

  # @return [Float] The vertical position of a value. A faster pace is higher, in the two forms.
  def position(value)
    share = (value - @low) / (@high - @low)
    @sets ? @y + share * @height : @y + @height - share * @height
  end

  # @return [Array<Array(Float, String)>] Each gridline and its label.
  def grid
    return [ [ 0.0, nil ], *pace_grid ] if @kind == "pace"

    ((@low / @step).ceil * @step..@high).step(@step).map { |value| [ value, @sets ? ShareCardStats.clock(value) : value.to_i.to_s ] }
  end

  # Round paces, from the fastest one down, with sufficient space for each label. The space between
  # two paces is not constant, because the axis is a speed.
  def pace_grid
    unit = @pace[:meters] >= 1000 ? 30 : 15
    fastest = (@pace[:meters] / @high / unit).ceil * unit
    (fastest..[ fastest, MAX_PACE_LABEL ].max).step(unit).each_with_object([]) do |seconds, all|
      speed = @pace[:meters] / seconds.to_f
      next if position(0) - position(speed) < LABEL_SPACE
      # After the first label, only full minutes.
      next if all.any? && ((seconds % 60).nonzero? || position(speed) - position(all.last[0]) < LABEL_SPACE)

      all << [ speed, ShareCardStats.clock(seconds) ]
    end
  end

  def gridline(value, text)
    y = position(value).round
    baseline = y >= @y + @height
    line = %(<line x1="#{@x}" x2="#{@x + @width}" y1="#{y}" y2="#{y}" stroke="#{baseline ? @theme.baseline : @theme.grid}" stroke-width="2"/>)
    return line if text.nil?

    %(#{line}<text x="#{@x + @width + AXIS_WIDTH}" y="#{y + 10}" text-anchor="end" class="label">#{text}</text>)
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
    @sets.map do |from, to, pace|
      left = @x + from / @duration * @width
      width = [ (to - from) / @duration * @width, MIN_BAR ].max
      radius = [ LINE_WIDTH, width / 2 ].min
      %(<path d="M#{left.round(1)},#{bottom} V#{(position(pace) + radius).round(1)} q0,#{-radius} #{radius},#{-radius} ) +
        %(h#{(width - 2 * radius).round(1)} q#{radius},0 #{radius},#{radius} V#{bottom}Z" fill="#{color}"/>)
    end
  end
end
