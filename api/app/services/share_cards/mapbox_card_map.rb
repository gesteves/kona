require "vips"

# The map of the true world for a share card, from the Static Images API of Mapbox. It asks for a plain
# map, with the logo and the credits that the terms of Mapbox need, and the renderer draws the route.
# Thus it needs no tileset, and Mapbox never gets the track.
# @see https://docs.mapbox.com/api/maps/static-images/
class MapboxCardMap < ApplicationService
  # The width of the full world at zoom 0, in pixels of an @2x image. Mapbox has tiles of 512px.
  WORLD_SIZE = 1024
  # A short route must not fill the card with one street corner.
  MAX_ZOOM = 16
  # The limit of Mapbox itself.
  MAX_MAPBOX_ZOOM = 22
  MAX_BYTES = 10.megabytes
  # ⚠️ The request of the preview waits for this render. Refer to Admin::ShareCardsController.
  TIMEOUT = 8

  def initialize(store: ShareCardStore.new)
    @store = store
  end

  # @return [ShareCardMap::Result]
  # @raise [ShareCardMap::Error]
  def build(route, frame, style)
    world = route.map { |latitude, longitude, _| mercator(latitude, longitude) }
    base, center_x, center_y = frame.fit(world, max: WORLD_SIZE * 2**MAX_ZOOM)
    scale, left, top = frame.place(base, center_x, center_y, within: [ 1, 1 ])
    zoom = Math.log2(scale / WORLD_SIZE).clamp(0, MAX_MAPBOX_ZOOM).floor(2)
    # Mapbox takes the center of the image.
    center_x = left + frame.image_width / 2.0 / scale
    center_y = (top + frame.image_height / 2.0 / scale).clamp(0, 1)
    size = WORLD_SIZE * 2**zoom

    image = Vips::Image.new_from_buffer(fetch(style, center_x, center_y, zoom, frame), "")
    points = world.map { |x, y| [ (x - center_x) * size + frame.image_width / 2.0, (y - center_y) * size + frame.image_height / 2.0 ] }
    ShareCardMap::Result.new(image: ShareCardMap.opaque(image), points: points, credit: nil)
  rescue Vips::Error => e
    raise ShareCardMap::Error, "Mapbox gave an image that is not correct: #{e.message}"
  end

  private

  # @return [Array(Float, Float)] A position in Web Mercator, as a share of the world.
  def mercator(latitude, longitude)
    sine = Math.sin(latitude * Math::PI / 180)
    [ (longitude + 180) / 360.0, 0.5 - Math.log((1 + sine) / (1 - sine)) / (4 * Math::PI) ]
  end

  # @return [String] The bytes of the image.
  def fetch(style, x, y, zoom, frame)
    longitude = (x * 360 - 180).round(6)
    latitude = (Math.atan(Math.sinh(Math::PI * (1 - 2 * y))) * 180 / Math::PI).round(6)
    path = "#{style.delete_prefix('mapbox://styles/')}/static/#{longitude},#{latitude},#{zoom},0/#{frame.image_width / 2}x#{frame.image_height / 2}@2x"

    @store.basemap("mapbox", path) do
      token = ENV["MAPBOX_ACCESS_TOKEN"].presence || ENV["MAPBOX_SECRET_TOKEN"].presence
      raise ShareCardMap::Error, "There is no Mapbox token" if token.nil?

      url = "https://api.mapbox.com/styles/v1/#{path}?#{{ access_token: token }.to_query}"
      download(url, max_bytes: MAX_BYTES, timeout: TIMEOUT)&.dig(:body) || raise(ShareCardMap::Error, "Mapbox gave no map")
    end
  end
end
