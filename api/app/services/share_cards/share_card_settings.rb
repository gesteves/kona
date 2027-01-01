# The settings of one share card: the values of the form on top of the default values of the activity.
#
# ⚠️ Each value goes into an SVG or into the URL of a request, and it comes from a form. Thus this
# class changes each one into a safe type, and nothing downstream reads the raw form.
class ShareCardSettings
  # The position of the map, for each format: each map has a different shape, thus one position is not
  # correct for all of them. The "square" format and the stats formats have no map.
  VIEWS = %w[story post wide].index_with { |format| %w[zoom x y].index_with { |name| "#{format}_#{name}" } }.freeze

  DEFAULTS = {
    "style" => "light",
    "format" => "story",
    "show_map" => true,
    "hide_first" => 0.0,
    "hide_last" => 0.0,
    "route_color" => "#bf0222",
    "route_width" => 8.0,
    **VIEWS.values.flat_map(&:values).index_with(0.0)
  }.freeze

  # Each style of a card, and the style of the map that goes with it until the owner selects a different
  # one.
  STYLES = { "light" => StaticMap::DEFAULT_STYLE_URL, "dark" => "mapbox://styles/mapbox/dark-v11" }.freeze

  # The formats that show the logo and the stats only, on a transparent background: in a column, and in a row.
  STATS_FORMATS = %w[stats stats_row].freeze

  # The settings that change an image of those formats.
  STATS_FORMAT_KEYS = %w[format style stats].freeze

  # The settings of the map that all the formats with a map use.
  MAP_KEYS = %w[hide_first hide_last map_style route_color route_width].freeze

  # The settings that are a list of keys. A form sends each one as an array.
  LISTS = %w[stats charts].freeze

  KEYS = (%w[title subtitle map_style] + DEFAULTS.keys + LISTS).freeze

  MAX_TEXT_LENGTH = 200
  # The most meters or feet to hide at each end.
  MAX_HIDDEN = 500_000.0
  # Each step of 1 shows two times more detail, or two times more map. At 0, the route fits the map.
  ZOOM = (-2.0..2.0)
  # The pixels of the card that the map can move, at zoom 0.
  MOVE = (-3000.0..3000.0)
  ROUTE_WIDTH = (2.0..24.0)

  # @param data [Hash] The card data of ShareCardData.
  # @param given [Hash] The stored settings or the values of the form. Each other key is ignored.
  def initialize(data, given = {})
    @data = data
    @defaults = DEFAULTS.merge(
      data.slice("title", "subtitle"),
      "stats" => ShareCardStats.defaults(data["stats"], sport: data["sport"], workout: data["workout"]),
      "charts" => ShareCardCharts.defaults(data["charts"])
    )
    @given = given.to_h.stringify_keys.slice(*KEYS).compact
    @defaults["map_style"] = STYLES.fetch(choice("style", STYLES))
  end

  def [](key) = to_h.fetch(key)

  # @return [Hash] Each setting, with a safe value.
  def to_h
    @to_h ||= {
      "title" => text("title").presence || @defaults["title"],
      "subtitle" => text("subtitle"),
      "style" => choice("style", STYLES),
      "format" => choice("format", ShareCardRenderer::FORMATS),
      "show_map" => boolean("show_map"),
      "hide_first" => number("hide_first", 0.0..MAX_HIDDEN),
      "hide_last" => number("hide_last", 0.0..MAX_HIDDEN),
      "map_style" => choice("map_style", StaticMap::STYLE_PRESETS),
      "route_color" => value("route_color").to_s.match?(/\A#\h{6}\z/) ? value("route_color").downcase : DEFAULTS["route_color"],
      "route_width" => number("route_width", ROUTE_WIDTH),
      "stats" => list("stats", ShareCardStats::KEYS & @data["stats"].keys, stats_only? ? ShareCardStats::KEYS.size : ShareCardStats::COUNT),
      "charts" => list("charts", @data["charts"].pluck("kind"), ShareCardCharts::COUNT)
    }.merge(*VIEWS.values.map { |view| { view["zoom"] => number(view["zoom"], ZOOM), view["x"] => number(view["x"], MOVE), view["y"] => number(view["y"], MOVE) } })
  end

  # @return [Boolean] True for a format that shows the logo and the stats only.
  def stats_only? = STATS_FORMATS.include?(choice("format", ShareCardRenderer::FORMATS))

  # @return [Hash] The settings that one format uses. Thus a move of the Story map does not make the
  #   Post again. ⚠️ The maximum of stats comes from this format, and not from the one that the page shows.
  def for_format(format)
    settings = self.class.new(@data, @given.merge("format" => format)).to_h
    return settings.slice(*STATS_FORMAT_KEYS) if STATS_FORMATS.include?(format)

    settings = settings.except(*VIEWS.except(format).values.flat_map(&:values))
    VIEWS.key?(format) ? settings : settings.except(*MAP_KEYS).merge("show_map" => false)
  end

  # @return [Hash] The zoom, x, and y of the map of one format, with symbol keys.
  def view(format) = VIEWS.fetch(format).to_h { |name, key| [ name.to_sym, self[key] ] }

  # The settings that the owner changed. The store keeps these only, thus a better default, for
  # example a Zwift route that arrives later, still gets to the card.
  # @return [Hash]
  def changes
    to_h.reject { |key, value| value == @defaults[key] }
  end

  private

  def value(key) = @given.fetch(key, @defaults[key])

  def text(key) = value(key).to_s.scrub.squish.first(MAX_TEXT_LENGTH)

  # @param allowed [Hash] The values that are correct, as keys.
  def choice(key, allowed) = allowed.key?(value(key)) ? value(key) : @defaults[key]

  def boolean(key) = ActiveModel::Type::Boolean.new.cast(value(key)) || false

  # @param allowed [Array<String>] The keys that the activity has data for.
  # @return [Array<String>] The keys in the order of the owner, which is their order on the card. It can be
  #   empty: the owner can turn each one off.
  def list(key, allowed, max) = (Array(value(key)).map(&:to_s) & allowed).first(max)

  def number(key, range)
    number = Float(value(key), exception: false)
    number&.finite? ? number.clamp(range) : @defaults[key]
  end
end
