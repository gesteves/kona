require "uri"
require "vips"

# Draws one share card and gives a PNG. It writes the card as an SVG, and libvips puts that SVG on the
# base map.
#
# The vertical space has two values only, from a baseline to the top of the next capitals: GAP in a
# group, and SECTION between two groups. The map has one height on each card of a format, and the charts
# take the space that the text leaves. The map is above the text, or at its right on the "wide" format.
# With no chart, a map above the text takes that space. If there is no such map, the title and the stats
# get larger.
class ShareCardRenderer
  # The width of a map, and of each card with no map at its right.
  WIDTH = 1080

  # A size of a card.
  # @!attribute width [Integer] A card that is wider than WIDTH has its map at the right of the text.
  # @!attribute map_height [Integer] The height of the map, which does not change with the activity.
  # @!attribute clear_top [Integer] The pixels at the top that the controls of Instagram cover.
  # @!attribute map_padding [Integer] The pixels between the route and the edges of the map.
  Format = Data.define(:width, :height, :map_height, :clear_top, :map_padding) do
    def initialize(width: WIDTH, map_height: 0, clear_top: 0, map_padding: 0, **) = super

    # @return [Boolean] True when the map is at the right of the text.
    def side_map? = width > WIDTH
  end

  FORMATS = {
    "story" => Format.new(height: 1920, map_height: 828, clear_top: 250, map_padding: 70),
    "post" => Format.new(height: 1350, map_height: 300, map_padding: 48),
    # With no map.
    "square" => Format.new(height: 1080),
    # The map is a square, and the text at its left has the layout of the "square" format.
    "wide" => Format.new(width: 2160, height: 1080, map_height: 1080, map_padding: 70),
    # The size of a Story, with no map.
    "stats" => Format.new(height: 1920, clear_top: 250),
    # The stats in one row, for a horizontal photo or video.
    "stats_row" => Format.new(width: 1920, height: 1080)
  }.freeze

  # The map around the frame that #render_map adds, thus the owner can move the map and still see it.
  # ⚠️ Mapbox gives an image of 2560px at the most, on each side.
  BLEED_X = 540
  BLEED_Y = 500

  MARGIN = 72
  GAP = 28
  SECTION = 56

  # Large stats stay in one row when their size is at least this share of the size in two columns.
  ONE_ROW = 0.8

  # The space below the baseline that a letter such as "g" takes, as a share of the font size.
  DESCENDER = 0.14

  # The dots at the start and at the finish of the route.
  DOT_RADIUS = 16
  DOT_OUTLINE = 5
  DOT_DARK = "#061523".freeze
  DOT_START = "#9DD665".freeze

  # The scale of the two stats formats, when the stats fit at that size.
  STATS_SCALE = 1.75
  # The space between two stats in a row, before the scale.
  STATS_SPACE = 72

  # The logo of the admin header. The view box gives its aspect ratio.
  LOGO_FILE = Rails.root.join("app/views/layouts/_logo.html.erb")
  LOGO_VIEW_BOX = "0 0 741.59 202.81".freeze
  LOGO_WIDTH = 241
  LOGO_HEIGHT = 66

  # The words below each stat.
  STAT_LABELS = {
    "time" => "Time", "distance" => "Distance", "climbing" => "Climbing", "pace" => "Avg pace",
    "speed" => "Avg speed", "power" => "Avg power", "normalized_power" => "NP", "intensity" => "IF", "load" => "Load",
    "heart_rate" => "Avg HR", "cadence" => "Cadence", "calories" => "Calories"
  }.freeze

  # The steps of the time axis, in minutes, and the most labels on it.
  TIME_STEPS = [ 5, 10, 15, 20, 30, 60, 120, 180, 240 ].freeze
  TIME_LABELS = 5

  Text = ShareCardText

  # @param data [Hash] The card data of ShareCardData.
  # @param settings [ShareCardSettings]
  # @param format [String] A key of FORMATS.
  def initialize(data:, settings:, format:)
    @data = data
    @settings = settings
    @format = FORMATS.fetch(format)
    @stats_row = format == "stats_row"
    @stats_only = ShareCardSettings::STATS_FORMATS.include?(format)
    @view = settings.view(format) if ShareCardSettings::VIEWS.key?(format)
    @theme = @stats_only ? ShareCardTheme.transparent(settings["style"]) : ShareCardTheme.for(settings["style"])
  end

  # @return [String] The bytes of the PNG.
  # @raise [ShareCardMap::Error] When the map is not available.
  def render
    return render_stats if @stats_only

    measure
    map = draw_map
    svg = document([ map && map_svg(map), text_svg, stats_svg, charts_svg, footer_svg ].compact.join)

    canvas = Vips::Image.black(@format.width, @format.height, bands: 3).linear([ 1 ] * 3, @theme.background_rgb).cast(:uchar).copy(interpretation: :srgb)
    canvas = canvas.insert(map.image, @map_left, 0) if map
    card = canvas.composite(Vips::Image.svgload_buffer(svg), :over).flatten(background: @theme.background_rgb)
    card = map.with_labels(card, left: @map_left) if map
    card.pngsave_buffer(strip: true)
  end

  # The map and the route only, with a bleed, for the page to move below the pointer.
  # @return [String, nil] The bytes of a JPEG, or nil for a card with no map.
  # @raise [ShareCardMap::Error] When the map is not available.
  def render_map
    measure
    map = draw_map(bleed_x: BLEED_X, bleed_y: BLEED_Y) or return

    width, height = map.image.width, map.image.height
    svg = document(route_svg(map, width, height), width, height)
    drawn = map.image.composite(Vips::Image.svgload_buffer(svg), :over).flatten(background: 255)
    map.with_labels(drawn).jpegsave_buffer(Q: 80, strip: true)
  end

  private

  # The logo and the stats below it, in the center of a transparent card.
  # @return [String] The bytes of the PNG.
  def render_stats
    stats, width, height = @stats_row ? stats_row : stats_column

    # Many stats get smaller together, and stay between the controls of Instagram.
    scale = [ (@format.height - 2.0 * [ @format.clear_top, MARGIN ].max) / height, (@format.width - 2.0 * MARGIN) / width, STATS_SCALE ].min.round(4)
    svg = %(<g transform="translate(#{@format.width / 2} #{((@format.height - height * scale) / 2).round}) scale(#{scale})">#{logo_svg(-LOGO_WIDTH / 2, 0)}#{stats}</g>)
    Vips::Image.svgload_buffer(document(svg)).pngsave_buffer(strip: true)
  end

  # The stats, one below the other. The horizontal center of the card is at 0, and the logo ends at LOGO_HEIGHT.
  # @return [Array(String, Integer, Integer)] The SVG, and the width and the height with the logo.
  def stats_column
    y = LOGO_HEIGHT
    stats = @settings["stats"].map do |key|
      stat, y = centered_stat(key, 0, y + SECTION)
      stat
    end
    [ stats.join, [ LOGO_WIDTH, *centered_widths ].max, y ]
  end

  # The same as #stats_column, with the stats in one row.
  # @return [Array(String, Integer, Integer)]
  def stats_row
    widths = centered_widths
    width = widths.sum + STATS_SPACE * [ widths.size - 1, 0 ].max
    x = -width / 2.0
    y = LOGO_HEIGHT
    stats = @settings["stats"].zip(widths).map do |key, stat_width|
      stat, y = centered_stat(key, (x + stat_width / 2.0).round, LOGO_HEIGHT + STATS_SPACE)
      x += stat_width + STATS_SPACE
      stat
    end
    [ stats.join, [ LOGO_WIDTH, width ].max, y ]
  end

  # One stat with its label above it.
  # @param x [Integer] The center of the stat.
  # @param y [Integer] The top of the label.
  # @return [Array(String, Integer)] The SVG, and the bottom of the value.
  def centered_stat(key, x, y)
    label_y = y + Text.capitals(Text::STAT_LABEL, Text::MONO)
    value_y = label_y + GAP + Text.capitals(Text::STAT)
    svg = %(<text x="#{x}" y="#{label_y}" text-anchor="middle" class="label" style="font-size:#{Text::STAT_LABEL}px">#{stat_label(key).upcase}</text>) +
      %(<text x="#{x}" y="#{value_y}" text-anchor="middle" class="heading" font-size="#{Text::STAT}">#{stat_text(key)}</text>)
    [ svg, value_y ]
  end

  # @return [Array<Integer>] The width of each stat of #centered_stat.
  def centered_widths
    @settings["stats"].map do |key|
      [ Text.width(stat_label(key).upcase, Text::STAT_LABEL, Text::LABEL_FONT), Text.width(stat_text(key), Text::STAT, Text::TITLE_FONT) ].max
    end
  end

  # @return [String] The value and its unit.
  def stat_text(key) = @data["stats"][key].compact.join(" ")

  # Decides each height and each position of the card.
  def measure
    beside = map? && @format.side_map?
    @map_left = beside ? WIDTH : 0
    @content_width = (beside ? WIDTH : @format.width) - 2 * MARGIN
    @map_height = @format.map_height
    @title_size, @title_lines = Text.fit_title(@settings["title"], @content_width)
    @subtitle = Text.truncate(@settings["subtitle"], Text::SUBTITLE, Text::SUBTITLE_FONT, @content_width)
    @stats = @settings["stats"]
    @charts = charts

    label = Text.capitals(Text::LABEL)
    @logo_top = @format.height - MARGIN - LOGO_HEIGHT
    # A descender in the last line of the title takes part of the gap below it.
    @descender = descender
    text = label + GAP + Text.capitals(@title_size) + (@title_lines.size - 1) * @title_size + @descender
    text += GAP + Text.capitals(Text::SUBTITLE, Text::BODY) if @subtitle.present?
    stats = @stats.any? ? SECTION + Text.capitals(Text::STAT) + GAP + label : 0

    # With no map above it, the text starts below the controls of Instagram.
    @top = map? && !beside ? @map_height : [ @format.clear_top, MARGIN ].max - SECTION
    space = @logo_top - @top - text - stats - 2 * SECTION
    if @charts.any?
      titles = @charts.size * (label + GAP) + (@charts.size - 1) * SECTION
      @chart_height = (space - SECTION - titles - GAP - label) / @charts.size
    elsif map? && !beside
      # With no chart, the map takes the space. Mapbox needs an even height.
      @top = @map_height += space - space % 2
    else
      enlarge
    end
  end

  # Makes the title and the stats larger, for a card with no chart and no map above the text. The stats
  # are at the bottom, thus the space that stays is between the two groups.
  def enlarge
    bottom = @logo_top - SECTION
    @large_stats = large_stats
    @stats_top = bottom - @large_stats[:height] if @large_stats
    others = Text.capitals(Text::LABEL) + GAP
    others += GAP + Text.capitals(Text::SUBTITLE, Text::BODY) if @subtitle.present?
    # A line can have a descender, which is not in the height that Text.fill_title measures.
    height = (@stats_top || bottom) - SECTION - @top - SECTION - others
    size, lines = Text.fill_title(@settings["title"], @content_width, height - (Text::LARGE_TITLE * DESCENDER).round)
    return if size.nil? || size < @title_size

    @title_size, @title_lines = size, lines
    @descender = descender
  end

  # The arrangement of the large stats: one row, or two columns when one row makes the text much smaller.
  # @return [Hash, nil] :size, :rows, :column (the width of a column, with its gap), and :height. Nil with no stats.
  def large_stats
    return if @stats.empty?

    stats = labeled_stats
    label = Text.capitals(Text::STAT_LABEL, Text::MONO)
    options = [ stats.size, 2 ].uniq.filter_map do |columns|
      column = (@content_width + SECTION) / columns
      size = Text::LARGE_STAT.step(Text::STAT_MIN, -6).find { |candidate| stat_widths(stats, candidate, Text::STAT_LABEL).max <= column - SECTION }
      next if size.nil?

      rows = stats.each_slice(columns).to_a
      { size: size, rows: rows, column: column, height: rows.size * (Text.capitals(size) + GAP + label) + (rows.size - 1) * SECTION }
    end
    largest = options.pluck(:size).max
    options.find { |option| option[:size] >= largest * ONE_ROW }
  end

  # @return [Integer] The space below the last line of the title.
  def descender = @title_lines.last.to_s.match?(/[gjpqyQ,]/) ? (@title_size * DESCENDER).round : 0

  # @return [Array<ShareCardChart>] The charts that the owner selected.
  def charts
    @data["charts"].select { |chart| @settings["charts"].include?(chart["kind"]) }.map do |chart|
      ShareCardChart.new(chart, pace: pace_unit, duration: @data["duration"], sport: @data["sport"], imperial: imperial?, theme: @theme)
    end
  end

  def imperial? = @data["unit"] == "imperial"

  def pace_unit = ShareCardStats.pace_unit(@data["sport"], imperial?)

  def map? = @view.present? && route.any?

  # @return [Array] The part of the route that the owner did not hide.
  def route = @route ||= ShareCardRoute.visible(@data, @settings)

  def draw_map(**bleed)
    return unless map?

    frame = ShareCardMap::Frame.new(width: WIDTH, height: @map_height, top: @format.clear_top, padding: @format.map_padding, **@view, **bleed)
    ShareCardMap.build(route: route, frame: frame, world: ZwiftWorld.named(@data["world"]), style: @settings["map_style"])
  end

  # The route and the credit, at the position of the map on the card.
  def map_svg(map)
    %(<g transform="translate(#{@map_left} 0)">#{route_svg(map, WIDTH, @map_height)}#{credit_svg(map.credit) if map.credit}</g>)
  end

  # The route in its color, with a white outline, and its two dots. The dots go at the ends of the part
  # that shows, also when the owner hid the true start or the true end.
  # ⚠️ The clip keeps the route in the map: after a zoom, a part of it is outside, and it would go
  # across the text.
  def route_svg(map, map_width, map_height)
    line = map.points.map { |point| point.map { |value| value.round(1) }.join(",") }.join(" ")
    width = @settings["route_width"]
    svg = +%(<clipPath id="map"><rect width="#{map_width}" height="#{map_height}"/></clipPath><g clip-path="url(#map)">)
    svg << %(<polyline points="#{line}" class="route" stroke="#fff" stroke-width="#{width + 7}"/>)
    svg << %(<polyline points="#{line}" class="route" stroke="#{@settings['route_color']}" stroke-width="#{width}"/>)
    svg << start_dot(*map.points.first)
    svg << finish_dot(*map.points.last)
    svg << "</g>"
  end

  # A green dot with a white outline.
  # @return [String]
  def start_dot(x, y)
    x, y = x.round(1), y.round(1)
    %(<circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS + DOT_OUTLINE}" fill="#fff"/><circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS}" fill="#{DOT_START}"/>)
  end

  # A dark dot with the squares of a checkered flag, thus the two dots are different by more than
  # their color.
  # @return [String]
  def finish_dot(x, y)
    x, y = x.round(1), y.round(1)
    cell = DOT_RADIUS * 0.47
    squares = [ [ -1, -1 ], [ 1, -1 ], [ 0, 0 ], [ -1, 1 ], [ 1, 1 ] ].map do |column, row|
      %(<rect x="#{(x + (column - 0.5) * cell).round(2)}" y="#{(y + (row - 0.5) * cell).round(2)}" width="#{cell.round(2)}" height="#{cell.round(2)}"/>)
    end
    %(<circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS + DOT_OUTLINE}" fill="#fff"/><circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS}" fill="#{DOT_DARK}"/>) +
      %(<clipPath id="flag"><circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS - 3}"/></clipPath>) +
      %(<g clip-path="url(#flag)" fill="#fff">#{squares.join}</g>)
  end

  def credit_svg(credit)
    %(<rect x="#{WIDTH - 156}" y="#{@map_height - 48}" width="156" height="48" fill="#{@theme.background}" fill-opacity=".9"/>) +
      %(<text x="#{WIDTH - 78}" y="#{@map_height - 15}" text-anchor="middle" class="label">#{credit}</text>)
  end

  # The date and the time of the start, the title, and the subtitle. It moves @y to the last baseline, as each method below does.
  def text_svg
    @y = @top + SECTION + Text.capitals(Text::LABEL)
    date = @data["date"] && Date.parse(@data["date"]).strftime("%A, %B %-d, %Y").upcase
    date = [ date, @data["start_time"] ].compact.join(ShareCardSubtitle::SEPARATOR)
    svg = +%(<text x="#{MARGIN}" y="#{@y}" class="label">#{date}</text>)

    @y += GAP + Text.capitals(@title_size)
    @title_lines.each_with_index do |line, index|
      @y += @title_size if index.positive?
      # A large letter has space at its left, thus the title moves to align with the smaller text.
      svg << %(<text x="#{MARGIN - (@title_size * 0.04).round}" y="#{@y}" class="heading" font-size="#{@title_size}">#{Text.escape(line)}</text>)
    end
    @y += @descender
    return svg if @subtitle.blank?

    @y += GAP + Text.capitals(Text::SUBTITLE, Text::BODY)
    svg << %(<text x="#{MARGIN}" y="#{@y}" font-family="#{Text::BODY}" font-weight="300" font-size="#{Text::SUBTITLE}" fill="#{@theme.text}">#{Text.escape(@subtitle)}</text>)
  end

  # The stats, with the same space between each two. Four wide values can be too wide for the card,
  # thus all of them get smaller together.
  def stats_svg
    return if @stats.empty?
    return large_stats_svg if @large_stats

    @y += SECTION + Text.capitals(Text::STAT)
    stats = labeled_stats
    sizes = Text::STAT.step(Text::STAT_MIN, -6)
    size = sizes.find { |candidate| stat_widths(stats, candidate).sum + GAP * (stats.size - 1) <= @content_width } || Text::STAT_MIN
    widths = stat_widths(stats, size)
    # Fewer stats stay on the left, and do not go to the two edges.
    space = (@content_width - widths.sum) / [ stats.size - 1, ShareCardStats::COUNT - 1 ].max.to_f

    x = MARGIN.to_f
    label_y = @y + GAP + Text.capitals(Text::LABEL)
    svg = stats.zip(widths).map do |(label, value, unit), width|
      stat = stat_value(value, unit, x.round, @y, size) +
        %(<text x="#{x.round}" y="#{label_y}" class="label">#{label.upcase}</text>)
      x += width + space
      stat
    end
    @y = label_y
    svg.join
  end

  # The stats of #large_stats, in columns of the same width.
  def large_stats_svg
    size, rows, column = @large_stats.values_at(:size, :rows, :column)
    @y = @stats_top - SECTION
    rows.flat_map do |row|
      @y += SECTION + Text.capitals(size)
      value_y = @y
      @y += GAP + Text.capitals(Text::STAT_LABEL, Text::MONO)
      row.each_with_index.map do |(label, value, unit), index|
        x = MARGIN + index * column
        stat_value(value, unit, x, value_y, size) +
          %(<text x="#{x}" y="#{@y}" class="label" style="font-size:#{Text::STAT_LABEL}px">#{label.upcase}</text>)
      end
    end.join
  end

  # @return [String] The value of a stat, and its unit in a smaller size.
  def stat_value(value, unit, x, y, size)
    suffix = unit && %(<tspan font-size="#{unit_size(size)}" font-weight="400" dx="10">#{unit}</tspan>)
    %(<text x="#{x}" y="#{y}" class="heading" font-size="#{size}">#{value}#{suffix}</text>)
  end

  # @return [Array<Array(String, String, String)>] The label, the value, and the unit of each stat.
  def labeled_stats = @stats.map { |key| [ stat_label(key), *@data["stats"][key] ] }

  # The load of a ride is the TSS, and the load of a run or of a swim comes from a different formula.
  def stat_label(key)
    return "TSS" if key == "load" && @data["sport"] == "Cycling"
    return "Stroke rate" if key == "cadence" && ShareCardErg::SPORTS.include?(@data["sport"])

    STAT_LABELS.fetch(key)
  end

  # @return [Array<Integer>] The width of each stat: its value and its unit, or its label.
  def stat_widths(stats, size, label_size = Text::LABEL)
    stats.map do |label, value, unit|
      number = Text.width(value, size, Text::TITLE_FONT)
      number += 19 + Text.width(unit, unit_size(size), Text::UNIT_FONT) if unit
      [ number, Text.width(label.upcase, label_size, Text::LABEL_FONT) ].max
    end
  end

  def unit_size(size) = size * Text::UNIT / Text::STAT

  # The charts, one below the other, on one time axis.
  def charts_svg
    return if @charts.empty?

    width = @content_width - ShareCardChart::AXIS_WIDTH
    svg = @charts.map do |chart|
      @y += SECTION + Text.capitals(Text::LABEL)
      title = %(<text x="#{MARGIN}" y="#{@y}" class="label">#{chart.label.upcase}</text>)
      @y += GAP
      plot = chart.svg(x: MARGIN, y: @y, width: width, height: @chart_height)
      @y += @chart_height
      title + plot
    end
    svg.join + time_axis(width)
  end

  def time_axis(width)
    minutes = @data["duration"] / 60
    step = TIME_STEPS.find { |candidate| minutes / candidate <= TIME_LABELS } || TIME_STEPS.last
    y = @y + GAP + Text.capitals(Text::LABEL)
    (0..minutes).step(step).map do |minute|
      x = MARGIN + minute * 60.0 / @data["duration"] * width
      %(<text x="#{x.round}" y="#{y}" class="label">#{format('%d:%02d', minute / 60, minute % 60)}</text>)
    end.join
  end

  # The logo and the domain of the site, with their vertical centers on one line.
  def footer_svg
    site = URI(ENV["SITE_URL"].to_s).host.to_s.delete_prefix("www.").upcase
    baseline = @logo_top + (LOGO_HEIGHT + Text.capitals(Text::SITE, Text::MONO)) / 2
    logo_svg(MARGIN, @logo_top) +
      %(<text x="#{MARGIN + @content_width}" y="#{baseline}" text-anchor="end" class="label" style="font-size:#{Text::SITE}px">#{Text.escape(site)}</text>)
  end

  def logo_svg(x, y)
    logo = LOGO_FILE.read[%r{<svg[^>]*>(.*)</svg>}m, 1].gsub('fill="#020a0a"', %(fill="#{@theme.logo}"))
    %(<svg x="#{x}" y="#{y}" width="#{LOGO_WIDTH}" height="#{LOGO_HEIGHT}" viewBox="#{LOGO_VIEW_BOX}">#{logo}</svg>)
  end

  def document(body, width = @format.width, height = @format.height)
    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}">
        <defs><linearGradient id="heading" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#{@theme.heading.first}"/><stop offset="1" stop-color="#{@theme.heading.last}"/></linearGradient></defs>
        <style>
          .route { fill: none; stroke-linejoin: round; stroke-linecap: round }
          .label { font: 300 #{Text::LABEL}px "#{Text::MONO}"; fill: #{@theme.secondary} }
          .heading { font-family: "#{Text::SANS}"; font-weight: 700; fill: url(#heading) }
        </style>
        #{body}
      </svg>
    SVG
  end
end
