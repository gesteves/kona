# Draws a route on its map, as SVG: the line, the dot at the start, and the dot at the finish. The
# share cards and the map of the Home page both use it. These are functions with no I/O.
#
# ⚠️ The document around this must have the `.route` style. Refer to STYLE.
module ShareCardRouteSvg
  STYLE = ".route { fill: none; stroke-linejoin: round; stroke-linecap: round }".freeze

  # The dots at the start and at the finish of the route.
  DOT_RADIUS = 16
  DOT_OUTLINE = 5
  DOT_DARK = "#061523".freeze
  DOT_START = "#9DD665".freeze
  DOT_DNF = "#bf0222".freeze

  # The dots that can mark the finish.
  FINISHES = %w[flag dnf].freeze

  module_function

  # The route in its color, with a white outline, and its two dots. The dots go at the ends of the part
  # that shows, also when the owner hid the true start or the true end.
  # ⚠️ The clip keeps the route in the map: after a zoom, a part of it is outside, and it would go
  # across the text.
  # @param points [Array<Array(Float, Float)>] The route, in pixels of the map.
  # @param width [Integer] The width of the map.
  # @param height [Integer] The height of the map.
  # @param color [String] The color of the line, for example "#bf0222".
  # @param line_width [Numeric] The width of the line in its color.
  # @param finish [String] One of FINISHES.
  # @return [String]
  def draw(points, width:, height:, color:, line_width:, finish: "flag")
    line = points.map { |point| point.map { |value| value.round(1) }.join(",") }.join(" ")
    svg = +%(<clipPath id="map"><rect width="#{width}" height="#{height}"/></clipPath><g clip-path="url(#map)">)
    svg << %(<polyline points="#{line}" class="route" stroke="#fff" stroke-width="#{line_width + 7}"/>)
    svg << %(<polyline points="#{line}" class="route" stroke="#{color}" stroke-width="#{line_width}"/>)
    svg << start_dot(*points.first)
    svg << (finish == "dnf" ? dnf_dot(*points.last) : finish_dot(*points.last))
    svg << "</g>"
  end

  # The credit of a map, in a box at its right bottom corner. ⚠️ The document must have the `.label` style.
  # @param credit [String]
  # @param width [Integer] The width of the map.
  # @param height [Integer] The height of the map.
  # @param background [String] The color of the box.
  # @return [String]
  def credit(credit, width:, height:, background:)
    %(<rect x="#{width - 156}" y="#{height - 48}" width="156" height="48" fill="#{background}" fill-opacity=".9"/>) +
      %(<text x="#{width - 78}" y="#{height - 15}" text-anchor="middle" class="label">#{credit}</text>)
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

  # A red dot with a white X, for a race that the owner did not finish.
  # @return [String]
  def dnf_dot(x, y)
    x, y = x.round(1), y.round(1)
    %(<circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS + DOT_OUTLINE}" fill="#fff"/><circle cx="#{x}" cy="#{y}" r="#{DOT_RADIUS}" fill="#{DOT_DNF}"/>) +
      %(<path d="M#{x - 6} #{y - 6}l12 12m0 -12l-12 12" class="route" stroke="#fff" stroke-width="4"/>)
  end

  private_class_method :start_dot, :finish_dot, :dnf_dot
end
