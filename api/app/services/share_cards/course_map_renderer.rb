require "vips"

# Draws the map of the course of one activity: the base map, the line, and the two dots, with no text. It
# uses the map of the share cards.
#
# ⚠️ Each size here is in pixels of a card, which is 1080px wide, and #export makes all of them larger
# together. card_map_controller.js needs that width.
class CourseMapRenderer
  Shape = Data.define(:width, :height)

  SHAPES = {
    "landscape" => Shape.new(width: ShareCardRenderer::WIDTH, height: 810),
    "square" => Shape.new(width: ShareCardRenderer::WIDTH, height: 1080)
  }.freeze

  # ⚠️ 2560px is the largest image of Mapbox, on each side. Thus an export cannot have a bleed.
  EXPORT_WIDTH = 2560
  EXPORT_SCALE = Rational(EXPORT_WIDTH, ShareCardRenderer::WIDTH)

  PADDING = 70

  # @param shape [String] A key of SHAPES.
  # @return [Array(Integer, Integer)] The width and the height of the export.
  def self.export_size(shape) = SHAPES.fetch(shape).then { |size| [ size.width, size.height ] }.map { |side| (side * EXPORT_SCALE).to_i }

  # @param data [Hash] The data of CourseMapData.
  # @param settings [CourseMapSettings]
  # @param shape [String] A key of SHAPES.
  def initialize(data:, settings:, shape:)
    @data = data
    @settings = settings
    @shape = SHAPES.fetch(shape)
    @view = settings.view(shape)
  end

  # @return [String, nil] The bytes of a JPEG, or nil when the owner hid all of the route.
  # @raise [ShareCardMap::Error] When the map is not available.
  def preview = draw(frame)&.jpegsave_buffer(Q: 85, strip: true)

  # The map with a bleed, for the page to move below the pointer.
  # @return [String, nil] The bytes of a JPEG.
  # @raise [ShareCardMap::Error]
  def layer
    draw(frame.with(bleed_x: ShareCardRenderer::BLEED_X, bleed_y: ShareCardRenderer::BLEED_Y))&.jpegsave_buffer(Q: 80, strip: true)
  end

  # @return [String, nil] The bytes of the PNG in its full size.
  # @raise [ShareCardMap::Error]
  def export = draw(frame.scaled(EXPORT_SCALE), cache: false)&.pngsave_buffer(strip: true)

  private

  def frame = ShareCardMap::Frame.new(width: @shape.width, height: @shape.height, top: 0, padding: PADDING, **@view)

  # @param cache [Boolean] Refer to ShareCardMap.build.
  # @return [Vips::Image, nil]
  def draw(frame, cache: true)
    route = ShareCardRoute.shown(@data, @settings)
    return if route.empty?

    map = ShareCardMap.build(route: route, frame: frame, world: ZwiftWorld.named(@data["world"]), style: MapStyles::DEFAULT, cache: cache)
    map.with_labels(map.image.composite(Vips::Image.svgload_buffer(svg(map, frame)), :over).flatten(background: 255))
  end

  # ⚠️ The view box is in pixels of a card. Thus the line, the dots, and the credit have the same share of
  # the map at each size.
  def svg(map, frame)
    width, height = [ frame.image_width, frame.image_height ].map { |side| (side / frame.scale).to_i }
    points = map.points.map { |point| point.map { |value| value / frame.scale.to_f } }
    defaults = ShareCardSettings::DEFAULTS
    body = ShareCardRouteSvg.draw(points, width: width, height: height, color: defaults["route_color"], line_width: defaults["route_width"], finish: @settings["finish"])
    body += ShareCardRouteSvg.credit(map.credit, width: width, height: height, background: "#fff") if map.credit

    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="#{frame.image_width}" height="#{frame.image_height}" viewBox="0 0 #{width} #{height}">
        <style>#{ShareCardRouteSvg::STYLE} .label { font: 300 #{ShareCardText::LABEL}px "#{ShareCardText::MONO}"; fill: #{ShareCardTheme.for("light").secondary} }</style>
        #{body}
      </svg>
    SVG
  end
end
