require "uri"
require "vips"

# Draws one share card and gives a PNG. It writes the card as an SVG, and libvips puts that SVG on the
# base map.
#
# The vertical space has two values only, from a baseline to the top of the next capitals: GAP in a
# group, and SECTION between two groups. The map has one height on each card of a format, and the charts
# take the space that the text leaves.
class ShareCardRenderer
  # A size of a card.
  # @!attribute map_height [Integer] The height of the map, which does not change with the activity.
  # @!attribute clear_top [Integer] The pixels at the top that the controls of Instagram cover.
  # @!attribute map_padding [Integer] The pixels between the route and the edges of the map.
  Format = Data.define(:height, :map_height, :clear_top, :map_padding)

  FORMATS = {
    "story" => Format.new(height: 1920, map_height: 828, clear_top: 250, map_padding: 70),
    "post" => Format.new(height: 1350, map_height: 300, clear_top: 0, map_padding: 48),
    # The size of a Story, with no map.
    ShareCardSettings::STATS_FORMAT => Format.new(height: 1920, map_height: 0, clear_top: 250, map_padding: 0)
  }.freeze

  # The map around the frame that #render_map adds, thus the owner can move the map and still see it.
  # ⚠️ Mapbox gives an image of 2560px at the most, on each side.
  BLEED_X = 540
  BLEED_Y = 500

  WIDTH = 1080
  MARGIN = 72
  GAP = 28
  SECTION = 56
  CONTENT_WIDTH = WIDTH - 2 * MARGIN

  # The dots at the start and at the finish of the route.
  DOT_RADIUS = 16
  DOT_OUTLINE = 5
  DOT_DARK = "#061523".freeze
  DOT_START = "#9DD665".freeze

  # The scale of the "stats" format, when its stats fit at that size.
  STATS_SCALE = 1.75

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
    @stats_only = format == ShareCardSettings::STATS_FORMAT
    @view = settings.view(format) unless @stats_only
    @theme = @stats_only ? ShareCardTheme.transparent(settings["style"]) : ShareCardTheme.for(settings["style"])
  end

  # @return [String] The bytes of the PNG.
  # @raise [ShareCardMap::Error] When the map is not available.
  def render
    return render_stats if @stats_only

    measure
    map = draw_map
    svg = document([ map && route_svg(map, WIDTH, @top), map&.credit && credit_svg(map.credit), text_svg, stats_svg, charts_svg, footer_svg ].compact.join)

    canvas = Vips::Image.black(WIDTH, @format.height, bands: 3).linear([ 1 ] * 3, @theme.background_rgb).cast(:uchar).copy(interpretation: :srgb)
    canvas = canvas.insert(map.image, 0, 0) if map
    card = canvas.composite(Vips::Image.svgload_buffer(svg), :over).flatten(background: @theme.background_rgb)
    card = map.with_labels(card) if map
    card.pngsave_buffer(strip: true)
  end

  # The map and the route only, with a bleed, for the page to move below the pointer.
  # @return [String, nil] The bytes of a JPEG, or nil for a card with no map.
  # @raise [ShareCardMap::Error] When the map is not available.
  def render_map
    return if @stats_only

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
    label = Text.capitals(Text::STAT_LABEL, Text::MONO)
    value = Text.capitals(Text::STAT)
    y = LOGO_HEIGHT
    stats = @settings["stats"].map do |key|
      label_y = y + SECTION + label
      y = label_y + GAP + value
      %(<text y="#{label_y}" text-anchor="middle" class="label" style="font-size:#{Text::STAT_LABEL}px">#{stat_label(key).upcase}</text>) +
        %(<text y="#{y}" text-anchor="middle" class="heading" font-size="#{Text::STAT}">#{@data["stats"][key].compact.join(' ')}</text>)
    end

    # Many stats get smaller together, and stay between the controls of Instagram.
    scale = [ (@format.height - 2.0 * [ @format.clear_top, MARGIN ].max) / y, STATS_SCALE ].min.round(4)
    svg = %(<g transform="translate(#{WIDTH / 2} #{((@format.height - y * scale) / 2).round}) scale(#{scale})">#{logo_svg(-LOGO_WIDTH / 2, 0)}#{stats.join}</g>)
    Vips::Image.svgload_buffer(document(svg)).pngsave_buffer(strip: true)
  end

  # Decides each height and each vertical position of the card.
  def measure
    @title_size, @title_lines = Text.fit_title(@settings["title"], CONTENT_WIDTH)
    @subtitle = Text.truncate(@settings["subtitle"], Text::SUBTITLE, Text::SUBTITLE_FONT, CONTENT_WIDTH)
    @stats = @settings["stats"]
    @charts = charts

    label = Text.capitals(Text::LABEL)
    @logo_top = @format.height - MARGIN - LOGO_HEIGHT
    # A descender in the last line of the title takes part of the gap below it.
    @descender = @title_lines.last.to_s.match?(/[gjpqyQ,]/) ? (@title_size * 0.14).round : 0
    text = label + GAP + Text.capitals(@title_size) + (@title_lines.size - 1) * @title_size + @descender
    text += GAP + Text.capitals(Text::SUBTITLE, Text::BODY) if @subtitle.present?
    stats = @stats.any? ? SECTION + Text.capitals(Text::STAT) + GAP + label : 0

    # With no map, the text starts below the controls of Instagram.
    @top = map? ? @format.map_height : [ @format.clear_top, MARGIN ].max - SECTION
    space = @logo_top - @top - text - stats - 2 * SECTION
    if @charts.any?
      titles = @charts.size * (label + GAP) + (@charts.size - 1) * SECTION
      @chart_height = (space - SECTION - titles - GAP - label) / @charts.size
    elsif map?
      # With no chart, the map takes the space. Mapbox needs an even height.
      @top += space - space % 2
    end
  end

  # @return [Array<ShareCardChart>] The charts that the owner selected.
  def charts
    @data["charts"].select { |chart| @settings["charts"].include?(chart["kind"]) }.map do |chart|
      ShareCardChart.new(chart, pace: pace_unit, duration: @data["duration"], sport: @data["sport"], imperial: imperial?, theme: @theme)
    end
  end

  def imperial? = @data["unit"] == "imperial"

  def pace_unit = ShareCardStats.pace_unit(@data["sport"], imperial?)

  def map? = route.any?

  # @return [Array] The part of the route that the owner did not hide.
  def route = @route ||= ShareCardRoute.visible(@data, @settings)

  def draw_map(**bleed)
    return unless map?

    frame = ShareCardMap::Frame.new(width: WIDTH, height: @top, top: @format.clear_top, padding: @format.map_padding, **@view, **bleed)
    ShareCardMap.build(route: route, frame: frame, world: ZwiftWorld.named(@data["world"]), style: @settings["map_style"])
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
    %(<rect x="#{WIDTH - 156}" y="#{@top - 48}" width="156" height="48" fill="#{@theme.background}" fill-opacity=".9"/>) +
      %(<text x="#{WIDTH - 78}" y="#{@top - 15}" text-anchor="middle" class="label">#{credit}</text>)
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

    @y += SECTION + Text.capitals(Text::STAT)
    stats = @stats.map { |key| [ stat_label(key), *@data["stats"][key] ] }
    sizes = Text::STAT.step(Text::STAT_MIN, -6)
    size = sizes.find { |candidate| stat_widths(stats, candidate).sum + GAP * (stats.size - 1) <= CONTENT_WIDTH } || Text::STAT_MIN
    unit_size = unit_size(size)
    widths = stat_widths(stats, size)
    # Fewer stats stay on the left, and do not go to the two edges.
    space = (CONTENT_WIDTH - widths.sum) / [ stats.size - 1, ShareCardStats::COUNT - 1 ].max.to_f

    x = MARGIN.to_f
    label_y = @y + GAP + Text.capitals(Text::LABEL)
    svg = stats.zip(widths).map do |(label, value, unit), width|
      suffix = unit && %(<tspan font-size="#{unit_size}" font-weight="400" dx="10">#{unit}</tspan>)
      stat = %(<text x="#{x.round}" y="#{@y}" class="heading" font-size="#{size}">#{value}#{suffix}</text>) +
        %(<text x="#{x.round}" y="#{label_y}" class="label">#{label.upcase}</text>)
      x += width + space
      stat
    end
    @y = label_y
    svg.join
  end

  # The load of a ride is the TSS, and the load of a run or of a swim comes from a different formula.
  def stat_label(key) = key == "load" && @data["sport"] == "Cycling" ? "TSS" : STAT_LABELS.fetch(key)

  # @return [Array<Integer>] The width of each stat: its value and its unit, or its label.
  def stat_widths(stats, size)
    stats.map do |label, value, unit|
      number = Text.width(value, size, Text::TITLE_FONT)
      number += 19 + Text.width(unit, unit_size(size), Text::UNIT_FONT) if unit
      [ number, Text.width(label.upcase, Text::LABEL, Text::LABEL_FONT) ].max
    end
  end

  def unit_size(size) = size * Text::UNIT / Text::STAT

  # The charts, one below the other, on one time axis.
  def charts_svg
    return if @charts.empty?

    width = CONTENT_WIDTH - ShareCardChart::AXIS_WIDTH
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

  # The logo and the domain of the site, on the same baseline.
  def footer_svg
    site = URI(ENV["SITE_URL"].to_s).host.to_s.delete_prefix("www.").upcase
    logo_svg(MARGIN, @logo_top) +
      %(<text x="#{WIDTH - MARGIN}" y="#{@logo_top + LOGO_HEIGHT}" text-anchor="end" class="label" style="font-size:#{Text::SITE}px">#{Text.escape(site)}</text>)
  end

  def logo_svg(x, y)
    logo = LOGO_FILE.read[%r{<svg[^>]*>(.*)</svg>}m, 1].gsub('fill="#020a0a"', %(fill="#{@theme.logo}"))
    %(<svg x="#{x}" y="#{y}" width="#{LOGO_WIDTH}" height="#{LOGO_HEIGHT}" viewBox="#{LOGO_VIEW_BOX}">#{logo}</svg>)
  end

  def document(body, width = WIDTH, height = @format.height)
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
