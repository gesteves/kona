# The base map of a share card, and the route in pixels of that map. The two maps give the same
# result, thus the renderer draws each route with the same line and the same dots.
module ShareCardMap
  class Error < StandardError; end

  # @!attribute image [Vips::Image] The map, at the exact size of the frame with its bleed.
  # @!attribute points [Array<Array(Float, Float)>] The route, in pixels from the top left corner.
  # @!attribute credit [String, nil] The credit to draw. Mapbox puts its own credit in the image.
  # @!attribute labels [Array(Vips::Image, Vips::Image), nil] The labels of the map on black, and the
  #   same labels on white. Nil for a map with no labels.
  Result = Data.define(:image, :points, :credit, :labels) do
    def initialize(labels: nil, **) = super

    # Puts the labels of the map on top of the route. The two images are different only where the
    # background shows, thus the difference is the share of the background in each pixel.
    # @param drawn [Vips::Image] The map with the route on it, at the top of the image.
    # @param left [Integer] The position of the map in that image.
    # @return [Vips::Image]
    def with_labels(drawn, left: 0)
      return drawn if labels.nil?

      black, white = labels
      area = drawn.crop(left, 0, black.width, black.height)
      drawn.insert((area * ((white - black) / 255.0) + black).cast(:uchar).copy(interpretation: :srgb), left, 0)
    end
  end

  # The part of a map that a card shows.
  # @!attribute top [Integer] The pixels at the top that the route must not use.
  # @!attribute padding [Integer] The pixels around the route.
  # @!attribute zoom [Float] 0 fits the route in the frame. Refer to ShareCardSettings::ZOOM.
  # @!attribute x [Float] The pixels that the owner moved the map to the right, at zoom 0.
  # @!attribute y [Float] The same, down.
  # @!attribute bleed_x [Integer] The pixels of map to add at the left and at the right of the frame.
  # @!attribute bleed_y [Integer] The same, above and below.
  # @!attribute scale [Numeric] The pixels of this frame for one pixel of a card. Refer to #scaled.
  Frame = Data.define(:width, :height, :top, :padding, :zoom, :x, :y, :bleed_x, :bleed_y, :scale) do
    def initialize(zoom: 0.0, x: 0.0, y: 0.0, bleed_x: 0, bleed_y: 0, scale: 1, **) = super

    # The same part of the map in a larger image.
    # @param factor [Numeric]
    # @return [Frame]
    def scaled(factor)
      sizes = %i[width height top bleed_x bleed_y].to_h { |name| [ name, (public_send(name) * factor).round ] }
      with(**sizes, padding: padding * factor, x: x * factor, y: y * factor, scale: scale * factor)
    end

    # @param points [Array<Array(Float, Float)>] The route, in any flat unit.
    # @param max [Numeric] The largest scale that fits a route by itself, in pixels of a card. ⚠️ It
    #   applies before the zoom, or the zoom would do nothing for a short route.
    # @return [Array(Float, Float, Float)] The pixels for one unit at zoom 0, and the center of the route.
    def fit(points, max:)
      xs, ys = points.transpose
      across = [ xs.max - xs.min, Float::EPSILON ].max
      down = [ ys.max - ys.min, Float::EPSILON ].max
      scale = [ (width - 2 * padding) / across, (height - top - 2 * padding) / down, max * self.scale ].min
      [ scale, (xs.min + xs.max) / 2, (ys.min + ys.max) / 2 ]
    end

    # The point of the frame that the center of the route goes on. The zoom keeps it in place.
    # ⚠️ card_map_controller.js does the same math as this and #place, thus the map does not jump when
    # the owner lets it go.
    def anchor = [ width / 2.0, (height + top) / 2.0 ]

    # Applies the zoom and the move of the owner.
    # @param scale [Float] The pixels for one unit at zoom 0.
    # @param center_x [Float] The position on the map that is on the anchor before the move.
    # @param within [Array(Numeric, Numeric)] The size of the full map. The anchor stays on the map.
    # @return [Array(Float, Float, Float)] The pixels for one unit, and the position on the map of the
    #   top left corner of the image.
    def place(scale, center_x, center_y, within:)
      center_x = (center_x - x / scale).clamp(0, within[0])
      center_y = (center_y - y / scale).clamp(0, within[1])
      scale *= 2**zoom
      [ scale, center_x - (anchor[0] + bleed_x) / scale, center_y - (anchor[1] + bleed_y) / scale ]
    end

    # The size of the image, with the bleed.
    def image_width = width + 2 * bleed_x
    def image_height = height + 2 * bleed_y
  end

  # @param route [Array] The visible part of the route, from ShareCardRoute.
  # @param world [ZwiftWorld, nil] The Zwift world, or nil for the true world.
  # @param style [String] A key of MapStyles::PRESETS, for a map of the true world.
  # @param cache [Boolean] False for an image that is too large for Redis.
  # @param labels [Boolean] False for no labels on top of the route. It saves two requests.
  # @return [Result]
  # @raise [Error] When the map is not available.
  def self.build(route:, frame:, world:, style:, cache: true, labels: true)
    world ? ZwiftCardMap.new.build(route, frame, world) : MapboxCardMap.new(store: cache ? ShareCardStore.new : nil).build(route, frame, style, labels: labels)
  end

  # @param image [Vips::Image]
  # @return [Vips::Image] The image in sRGB, with no alpha channel.
  def self.opaque(image)
    image = image.colourspace(:srgb)
    image.has_alpha? ? image.flatten(background: 255) : image
  end
end
