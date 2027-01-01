require "vips"

# The map of the newest activity on the Home page: the route only, with no text.
#
# ⚠️ It shows the full track, and it hides no start and no finish. Thus it must stay behind the owner
# session, and no page can offer it as an image to share.
class ActivityMap
  # Two times the size on the screen. ⚠️ The shape must be the same as the `aspect-ratio` in
  # _latest-activities.scss.
  WIDTH = 700
  HEIGHT = 500
  PADDING = 48

  def initialize(intervals: Intervals.new)
    @intervals = intervals
  end

  # @param activity_id [String] The Intervals.icu activity id.
  # @return [String, nil] The bytes of a JPEG, or nil for an activity with no route or with no map.
  # @raise [ApplicationService::HttpError] If Intervals.icu does not give the activity.
  # @raise [ShareCardMap::Error] When the map is not available.
  def render(activity_id)
    activity = @intervals.activity!(activity_id)
    route, world = ShareCardData.route(activity, Array(@intervals.activity_streams(activity_id, types: %w[time latlng])))
    return if route.empty?

    frame = ShareCardMap::Frame.new(width: WIDTH, height: HEIGHT, top: 0, padding: PADDING)
    map = ShareCardMap.build(route: route, frame: frame, world: world, style: StaticMap::DEFAULT_STYLE_URL)
    drawn = map.image.composite(Vips::Image.svgload_buffer(svg(map.points)), :over).flatten(background: 255)
    map.with_labels(drawn).jpegsave_buffer(Q: 80, strip: true)
  end

  private

  def svg(points)
    defaults = ShareCardSettings::DEFAULTS
    route = ShareCardRouteSvg.draw(points, width: WIDTH, height: HEIGHT, color: defaults["route_color"], line_width: defaults["route_width"])
    %(<svg xmlns="http://www.w3.org/2000/svg" width="#{WIDTH}" height="#{HEIGHT}"><style>#{ShareCardRouteSvg::STYLE}</style>#{route}</svg>)
  end
end
