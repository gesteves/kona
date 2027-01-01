require "vips"

# The map of a Zwift world for a share card: a part of the world map of Zwift. Zwift gets a credit on
# the card.
class ZwiftCardMap < ApplicationService
  # ⚠️ The world maps are as much as 8192x6144. One file on the disk of the worker is much cheaper than
  # one copy in Redis, and libvips reads only the part that it needs. A deploy removes the files.
  DIRECTORY = Rails.root.join("tmp/zwift-maps")
  MAX_BYTES = 30.megabytes
  TIMEOUT = 8

  # A larger scale makes the map unclear, thus only the zoom of the owner goes above it. This and the blur
  # are in pixels of a card.
  MAX_SCALE = 1.6
  BLUR = 80

  CREDIT = "© Zwift".freeze

  # @return [ShareCardMap::Result]
  # @raise [ShareCardMap::Error]
  def build(route, frame, world)
    map = Vips::Image.new_from_file(file(world), access: :sequential)
    route = route.map { |latitude, longitude, _| world.project(latitude, longitude).then { |x, y| [ x * map.width, y * map.height ] } }

    scale, left, top = frame.place(*fit(route, frame, map), within: [ map.width, map.height ])
    image = cut(map, frame, scale, left, top)
    points = route.map { |x, y| [ (x - left) * scale, (y - top) * scale ] }
    ShareCardMap::Result.new(image: image, points: points, credit: CREDIT)
  rescue Vips::Error => e
    raise ShareCardMap::Error, "The map of #{world.name} is not correct: #{e.message}"
  end

  private

  # Fits the route, and then moves the frame to stay on the map where the map is large enough. Thus a
  # card has a blurred edge only when the owner moves the map, or when the world is too small.
  # @return [Array(Float, Float, Float)] The scale, and the position on the map of the anchor.
  def fit(route, frame, map)
    scale, *center = frame.fit(route, max: MAX_SCALE)
    # The smallest scale shows the full map.
    scale = [ scale, [ frame.width.to_f / map.width, frame.height.to_f / map.height ].min ].max

    sizes = [ [ frame.width, map.width ], [ frame.height, map.height ] ]
    position = center.zip(frame.anchor, sizes).map do |middle, anchor, (shown, full)|
      space = full - shown / scale
      start = space.negative? ? space / 2 : (middle - anchor / scale).clamp(0, space)
      start + anchor / scale
    end
    [ scale, *position ]
  end

  # Cuts the image out of the world map. Where the world map ends, the image gets a blurred copy of
  # the part that shows.
  def cut(map, frame, scale, left, top)
    from_x, to_x = edges(left, frame.image_width / scale, map.width)
    from_y, to_y = edges(top, frame.image_height / scale, map.height)
    part = ShareCardMap.opaque(map.crop(from_x, from_y, to_x - from_x, to_y - from_y).resize(scale)).copy_memory
    x = ((from_x - left) * scale).round
    y = ((from_y - top) * scale).round

    full = x <= 0 && y <= 0 && x + part.width >= frame.image_width && y + part.height >= frame.image_height
    return part.crop(-x, -y, frame.image_width, frame.image_height).copy_memory if full

    blurred(part, frame).insert(part, x, y).copy_memory
  end

  # @return [Array(Integer, Integer)] The first and the last pixel of the map that show, on one axis.
  def edges(start, length, full)
    first = start.floor.clamp(0, full - 1)
    [ first, ((start + length).ceil + 1).clamp(first + 1, full) ]
  end

  # ⚠️ It makes the blur at the size of a card, and then larger. A blur at the size of an export takes many
  # seconds and much memory, and it looks the same.
  # @return [Vips::Image] The part, large enough to fill the image, and blurred.
  def blurred(part, frame)
    width, height = [ frame.image_width, frame.image_height ].map { |side| (side / frame.scale).ceil }
    cover = part.resize([ width.to_f / part.width, height.to_f / part.height ].max * 1.001)
    blur = cover.crop((cover.width - width) / 2, (cover.height - height) / 2, width, height).gaussblur(BLUR).cast(:uchar)
    return blur if frame.scale == 1

    blur.resize(frame.scale.to_f * 1.001).crop(0, 0, frame.image_width, frame.image_height)
  end

  # @return [String] The path of the world map, after a download if the file is absent.
  def file(world)
    path = DIRECTORY.join(File.basename(URI(world.image).path))
    return path.to_s if path.exist?

    body = download(world.image, max_bytes: MAX_BYTES, timeout: TIMEOUT)&.dig(:body)
    raise ShareCardMap::Error, "Zwift gave no map of #{world.name}" if body.nil?

    DIRECTORY.mkpath
    # ⚠️ The rename is atomic, thus no render reads a part of a file.
    partial = DIRECTORY.join("#{path.basename}.#{SecureRandom.hex(4)}")
    partial.binwrite(body)
    partial.rename(path)
    path.to_s
  end
end
