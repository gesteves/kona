require "vips"

# The map of the true world for a share card, from the Static Images API of Mapbox. It asks for a plain
# map, with the logo and the credits that the terms of Mapbox need, and the renderer draws the route.
# Thus it needs no tileset, and Mapbox never gets the track.
#
# The labels go on top of the route. Mapbox cannot give the labels alone, thus this class gets the map
# two more times, with one color below the labels. Refer to ShareCardMap::Result#with_labels.
# @see https://docs.mapbox.com/api/maps/static-images/
class MapboxCardMap < ApplicationService
  include ParallelUpstreams

  # The width of the full world at zoom 0, in pixels of an @2x image. Mapbox has tiles of 512px.
  WORLD_SIZE = 1024
  # A short route must not fill the card with one street corner.
  MAX_ZOOM = 16
  # The limit of Mapbox itself.
  MAX_MAPBOX_ZOOM = 22
  MAX_BYTES = 10.megabytes
  # ⚠️ The request of the preview waits for this render. Refer to Admin::ShareCardsController.
  TIMEOUT = 8

  # The first label layer of each style. The overlay goes below it. The satellite style has no labels.
  LABEL_LAYERS = {
    "mapbox://styles/mapbox/outdoors-v12" => "road-label",
    "mapbox://styles/mapbox/streets-v12" => "road-label",
    "mapbox://styles/mapbox/light-v11" => "road-label-simple",
    "mapbox://styles/mapbox/dark-v11" => "road-label-simple",
    "mapbox://styles/mapbox/satellite-streets-v12" => "road-label",
    "mapbox://styles/mapbox/navigation-day-v1" => "road-intersection",
    "mapbox://styles/mapbox/navigation-night-v1" => "road-intersection"
  }.freeze
  LABEL_BACKGROUNDS = %w[#000000 #ffffff].freeze
  # The full world of Web Mercator.
  WORLD = [ [ [ -180, -85 ], [ 180, -85 ], [ 180, 85 ], [ -180, 85 ], [ -180, -85 ] ] ].freeze

  # @param store [ShareCardStore, nil] The cache of the images, or nil for no cache.
  def initialize(store: ShareCardStore.new)
    @store = store
  end

  # @param labels [Boolean] Refer to ShareCardMap.build.
  # @return [ShareCardMap::Result]
  # @raise [ShareCardMap::Error]
  def build(route, frame, style, labels: true)
    world = route.map { |latitude, longitude, _| mercator(latitude, longitude) }
    base, center_x, center_y = frame.fit(world, max: WORLD_SIZE * 2**MAX_ZOOM)
    scale, left, top = frame.place(base, center_x, center_y, within: [ 1, 1 ])
    # ⚠️ Mapbox reads two decimals only. The code rounds the zoom of the card first, thus a larger image
    # shows the same part of the map.
    zoom = Math.log2(scale / frame.scale / WORLD_SIZE).clamp(0, MAX_MAPBOX_ZOOM).floor(2)
    zoom = (zoom + Math.log2(frame.scale)).clamp(0, MAX_MAPBOX_ZOOM).round(2)
    # Mapbox takes the center of the image.
    center_x = left + frame.image_width / 2.0 / scale
    center_y = (top + frame.image_height / 2.0 / scale).clamp(0, 1)
    size = WORLD_SIZE * 2**zoom

    image, *over = images(style, center_x, center_y, zoom, frame, layer: (LABEL_LAYERS[style] if labels))
    points = world.map { |x, y| [ (x - center_x) * size + frame.image_width / 2.0, (y - center_y) * size + frame.image_height / 2.0 ] }
    ShareCardMap::Result.new(image: image, points: points, credit: nil, labels: over.presence)
  rescue Vips::Error => e
    raise ShareCardMap::Error, "Mapbox gave an image that is not correct: #{e.message}"
  end

  private

  # @return [Array(Float, Float)] A position in Web Mercator, as a share of the world.
  def mercator(latitude, longitude)
    sine = Math.sin(latitude * Math::PI / 180)
    [ (longitude + 180) / 360.0, 0.5 - Math.log((1 + sine) / (1 - sine)) / (4 * Math::PI) ]
  end

  # Gets the map, then its labels on each background, all at the same time.
  # ⚠️ The labels are `:sequential`: libvips then decodes them in small parts, and one card takes 200MB
  # less of the worker. The code can read such an image one time only.
  # @param layer [String, nil] The first label layer, or nil for the map only.
  # @return [Array<Vips::Image>]
  def images(style, x, y, zoom, frame, layer:)
    requests = { map: -> { fetch(style, x, y, zoom, frame) } }
    LABEL_BACKGROUNDS.each { |color| requests[color.to_sym] = -> { fetch(style, x, y, zoom, frame, color: color, layer: layer) } } if layer
    in_parallel(**requests).map do |name, bytes|
      ShareCardMap.opaque(Vips::Image.new_from_buffer(bytes, "", access: name == :map ? :random : :sequential))
    end
  end

  # @param color [String, nil] The color that hides the map below its labels. Nil for the map itself.
  # @param layer [String, nil] The first label layer.
  # @return [String] The bytes of the image.
  def fetch(style, x, y, zoom, frame, color: nil, layer: nil)
    longitude = (x * 360 - 180).round(6)
    latitude = (Math.atan(Math.sinh(Math::PI * (1 - 2 * y))) * 180 / Math::PI).round(6)
    path = "#{style.delete_prefix('mapbox://styles/')}/static/#{"#{overlay(color)}/" if color}#{longitude},#{latitude},#{zoom},0/#{frame.image_width / 2}x#{frame.image_height / 2}@2x"

    @store ? @store.basemap("mapbox", path) { request(path, layer) } : request(path, layer)
  end

  # @param path [String] The path of the image, below the styles of Mapbox.
  # @return [String] The bytes of the image.
  def request(path, layer)
    token = ENV["MAPBOX_ACCESS_TOKEN"].presence || ENV["MAPBOX_SECRET_TOKEN"].presence
    raise ShareCardMap::Error, "There is no Mapbox token" if token.nil?

    url = "https://api.mapbox.com/styles/v1/#{path}?#{{ access_token: token, before_layer: layer }.compact.to_query}"
    download(url, max_bytes: MAX_BYTES, timeout: TIMEOUT)&.dig(:body) || raise(ShareCardMap::Error, "Mapbox gave no map")
  end

  # @return [String] A Mapbox overlay that covers the full map with one color.
  def overlay(color)
    properties = { fill: color, "fill-opacity": 1, "stroke-opacity": 0 }
    shape = { type: "Feature", properties: properties, geometry: { type: "Polygon", coordinates: WORLD } }
    "geojson(#{ERB::Util.url_encode(shape.to_json)})"
  end
end
