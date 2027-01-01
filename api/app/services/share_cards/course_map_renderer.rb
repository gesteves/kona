require "vips"

# Draws the map of the course of one activity: the base map, the line, and the two dots, with no text. It
# uses the map of the share cards.
#
# ⚠️ The position of the map is in pixels of a card, which is 1080px wide, because card_map_controller.js
# needs that width. The line and the dots are in pixels of the export.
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

  # Two pixels for each pixel of the page, at the largest size of the map there.
  PREVIEW_WIDTH = 1920
  # The pixels of the layer for one pixel of a card.
  LAYER_SCALE = 1.5
  # The credit of Zwift must stay clear on a small screen, thus it is larger than on a card.
  CREDIT_SCALE = 1.6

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

  # ⚠️ It is a smaller copy of the export. Mapbox puts fewer and larger labels on a small map, thus a
  # small map of its own would not look like the export.
  # @return [String, nil] The bytes of a JPEG, or nil when the owner hid all of the route.
  # @raise [ShareCardMap::Error] When the map is not available.
  def preview = smaller(PREVIEW_WIDTH)&.jpegsave_buffer(Q: 85, strip: true)

  # The map with a bleed, for the page to move below the pointer. Its center is a copy of the export, thus
  # nothing changes when the owner takes the map. Only the bleed has less detail.
  # @return [String, nil] The bytes of a JPEG.
  # @raise [ShareCardMap::Error]
  def layer
    # ⚠️ The worker has 512MB. Thus the full size goes out of memory before the map with the bleed comes.
    center = smaller(@shape.width * LAYER_SCALE)
    return if center.nil?

    GC.start

    wide = frame.with(bleed_x: ShareCardRenderer::BLEED_X, bleed_y: ShareCardRenderer::BLEED_Y)
    width, height, left, top = [ wide.image_width, wide.image_height, wide.bleed_x, wide.bleed_y ].map { |side| (side * LAYER_SCALE).to_i }
    bleed = draw(wide, labels: false)
    bleed = bleed.resize(width.fdiv(bleed.width), vscale: height.fdiv(bleed.height))
    bleed.insert(center, left, top).jpegsave_buffer(Q: 80, strip: true)
  end

  # @return [String, nil] The bytes of the PNG in its full size.
  # @raise [ShareCardMap::Error]
  def export = full&.pngsave_buffer(strip: true)

  private

  def frame = ShareCardMap::Frame.new(width: @shape.width, height: @shape.height, top: 0, padding: PADDING, **@view)

  # @return [Vips::Image, nil] The map in the size of the export.
  def full = draw(frame.scaled(EXPORT_SCALE))

  # ⚠️ The first copy makes the pixels one time, in order. Without it, a resize of the full drawing takes 80MB
  # more.
  # @param width [Numeric]
  # @return [Vips::Image, nil] The map in a smaller size, in memory.
  def smaller(width) = full&.copy_memory&.resize(width.fdiv(EXPORT_WIDTH))&.copy_memory

  # ⚠️ Each map here is too large for the cache in Redis.
  # @param labels [Boolean] Refer to ShareCardMap.build.
  # @return [Vips::Image, nil]
  def draw(frame, labels: true)
    route = ShareCardRoute.shown(@data, @settings)
    return if route.empty?

    map = ShareCardMap.build(route: route, frame: frame, world: ZwiftWorld.named(@data["world"]), style: MapStyles::DEFAULT, cache: false, labels: labels)
    map.with_labels(map.image.composite(Vips::Image.svgload_buffer(svg(map, frame)), :over).flatten(background: 255))
  end

  # The view box is in pixels of the export. Thus the line and the dots have the same share of the map at
  # each size.
  def svg(map, frame)
    factor = (EXPORT_SCALE / frame.scale).to_f
    width, height = [ frame.image_width, frame.image_height ].map { |side| (side * factor).round }
    points = map.points.map { |point| point.map { |value| value * factor } }
    defaults = ShareCardSettings::DEFAULTS
    body = ShareCardRouteSvg.draw(points, width: width, height: height, color: defaults["route_color"], line_width: defaults["route_width"], finish: @settings["finish"])
    body += %(<g transform="scale(#{CREDIT_SCALE})">#{ShareCardRouteSvg.credit(map.credit, width: width / CREDIT_SCALE, height: height / CREDIT_SCALE, background: "#fff")}</g>) if map.credit

    <<~SVG
      <svg xmlns="http://www.w3.org/2000/svg" width="#{frame.image_width}" height="#{frame.image_height}" viewBox="0 0 #{width} #{height}">
        <style>#{ShareCardRouteSvg::STYLE} .label { font: 300 #{ShareCardText::LABEL}px "#{ShareCardText::MONO}"; fill: #{ShareCardTheme.for("light").secondary} }</style>
        #{body}
      </svg>
    SVG
  end
end
