# The colors of a share card, in the light mode and in the dark mode. Each one is a color of the site,
# from web/source/stylesheets/base/_props.scss, and the text has the color of the same part there.
#
# ⚠️ The route and its dots are not here: they are on a map, and the map does not change with the mode.
#
# @!attribute background [String, nil] Nil for a transparent card.
# @!attribute heading [Array<String>] The two colors of the gradient of the title and of the stats.
# @!attribute line [String] The color of each chart that is not the heart rate.
# @!attribute accent [String] The color of the heart rate. The site keeps its red in the dark mode.
# @!attribute fill [Float] The opacity of the area below a line.
ShareCardTheme = Data.define(:background, :text, :secondary, :heading, :logo, :line, :accent, :fill, :grid, :baseline) do
  # @param style [String] A key of ShareCardSettings::STYLES.
  # @return [ShareCardTheme]
  def self.for(style) = style == "dark" ? self::DARK : self::LIGHT

  # The one color of the stats formats, which the owner puts on a photo or on a video. The dark style
  # has black text, for a light photo. Those formats have no chart.
  # @param style [String] A key of ShareCardSettings::STYLES.
  # @return [ShareCardTheme]
  def self.transparent(style)
    color = style == "dark" ? "#000000" : "#FFFFFF"
    new(background: nil, text: color, secondary: color, heading: [ color, color ], logo: color,
        line: nil, accent: nil, fill: nil, grid: nil, baseline: nil)
  end

  # @return [Array<Integer>] The red, green, and blue of the background.
  def background_rgb = background.delete("#").scan(/../).map(&:hex)
end

ShareCardTheme::LIGHT = ShareCardTheme.new(
  background: "#FFFFFF", text: "#292929", secondary: "#666666", heading: %w[#0F3557 #092034], logo: "#000000",
  line: "#0F3557", accent: "#BF0222", fill: 0.1, grid: "#EBEBEB", baseline: "#ADADAD"
)

ShareCardTheme::DARK = ShareCardTheme.new(
  background: "#000000", text: "#EBEBEB", secondary: "#ADADAD", heading: %w[#EEF5FC #CBE2F6], logo: "#EBEBEB",
  line: "#CBE2F6", accent: "#BF0222", fill: 0.25, grid: "#292929", baseline: "#7A7A7A"
)
