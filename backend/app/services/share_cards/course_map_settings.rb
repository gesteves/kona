# The settings of one course map: the values of the form on top of the defaults. The style of the map and
# the line have no setting, and they are the defaults of a card.
class CourseMapSettings
  include SafeSettings

  # The position of the map, for each shape.
  VIEWS = %w[landscape square].index_with { |shape| %w[zoom x y].index_with { |name| "#{shape}_#{name}" } }.freeze

  DEFAULTS = {
    "shape" => "landscape",
    "finish" => "flag",
    "hide_first" => 0.0,
    "hide_last" => 0.0,
    **VIEWS.values.flat_map(&:values).index_with(0.0)
  }.freeze

  KEYS = DEFAULTS.keys.freeze

  # @param given [Hash] The stored settings or the values of the form. Each other key is ignored.
  def initialize(given = {})
    @defaults = DEFAULTS
    @given = given.to_h.stringify_keys.slice(*KEYS).compact
  end

  # @return [Hash] Each setting, with a safe value.
  def to_h
    @to_h ||= {
      "shape" => choice("shape", VIEWS),
      "finish" => choice("finish", ShareCardRouteSvg::FINISHES),
      "hide_first" => number("hide_first", 0.0..ShareCardSettings::MAX_HIDDEN),
      "hide_last" => number("hide_last", 0.0..ShareCardSettings::MAX_HIDDEN)
    }.merge(*VIEWS.values.map do |view|
      { view["zoom"] => number(view["zoom"], ShareCardSettings::ZOOM),
        view["x"] => number(view["x"], ShareCardSettings::MOVE), view["y"] => number(view["y"], ShareCardSettings::MOVE) }
    end)
  end

  # @return [Boolean] True for a race that the owner did not finish.
  def dnf? = self["finish"] == "dnf"

  # @return [Hash] The settings that one shape uses. Thus a move of one map does not make the other one again.
  def for_shape(shape)
    to_h.merge("shape" => shape).except(*VIEWS.except(shape).values.flat_map(&:values))
  end

  # @return [Hash] The zoom, x, and y of the map of one shape, with symbol keys.
  def view(shape) = VIEWS.fetch(shape).to_h { |name, key| [ name.to_sym, self[key] ] }
end
