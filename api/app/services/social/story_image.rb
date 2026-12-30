# Makes the 9:16 JPEG of a story from one photo and its framing. Where the photo does not cover the
# image, a blurred copy of the photo shows.
#
# ⚠️ The composer draws the same thing with app/javascript/lib/story_frame.js. A difference between the
# two posts an image that the owner did not see, thus one JSON file gives the cases to both specs.
module StoryImage
  WIDTH = 1080
  HEIGHT = 1920

  # The largest zoom, as a multiple of the zoom that fills the image.
  MAX_ZOOM = 3

  QUALITY = 90

  # The blur of the background, in pixels of the image. A larger number is a softer background, and 0 is no
  # blur. The preview in the composer reads this number too, thus a change here is the only one.
  # ⚠️ Above 100, the edge of the preview starts to fade. Refer to BACKDROP_MARGIN in
  # story_frame_controller.js.
  BLUR = 80

  # The background is a small image that this blurs and then enlarges. It uses little memory, and the eye
  # sees no difference.
  BACKDROP_SCALE = 10

  # Where the photo goes.
  #
  # - `zoom`: 1 shows the full photo.
  # - `x` and `y`: the distance from the center of the image to the center of the photo, as a part of the
  #   width and of the height of the image.
  Frame = Data.define(:width, :height, :zoom, :x, :y) do
    # Each value goes into its limits. A value that is not a number gives the default.
    # @param width [Integer] The width of the photo.
    # @param height [Integer] The height of the photo.
    def initialize(width:, height:, zoom: nil, x: nil, y: nil)
      fit = [ WIDTH.to_f / width, HEIGHT.to_f / height ]
      zoom = number(zoom, 1.0).clamp(1.0, MAX_ZOOM * fit.max / fit.min)
      scale = fit.min * zoom
      super(width: width, height: height, zoom: zoom,
            x: offset(x, width * scale / WIDTH), y: offset(y, height * scale / HEIGHT))
    end

    # @return [Float] The pixels of the image for one pixel of the photo.
    def scale = [ WIDTH.to_f / width, HEIGHT.to_f / height ].min * zoom

    # @return [Float] The left edge of the photo, in pixels of the image.
    def left = WIDTH * (0.5 + x) - width * scale / 2

    # @return [Float] The top edge of the photo, in pixels of the image.
    def top = HEIGHT * (0.5 + y) - height * scale / 2

    private

    # ⚠️ One limit is good for the two cases: a photo that is larger than the image cannot leave a gap at
    # an edge, and a smaller one cannot leave the image.
    # @param size [Float] The size of the photo, as a part of the image.
    def offset(value, size)
      limit = (size - 1).abs / 2
      number(value, 0.0).clamp(-limit, limit)
    end

    def number(value, default)
      number = Float(value, exception: false) if value
      number&.finite? ? number : default
    end
  end

  # @param bytes [String] The JPEG from SocialPhotos.
  # @param framing [Hash] `zoom:`, `x:`, and `y:`. Refer to Frame.
  # @return [String] The bytes of the JPEG.
  def self.render(bytes, **framing)
    require "vips"

    photo = Vips::Image.new_from_buffer(bytes, "", access: :sequential)
    frame = Frame.new(width: photo.width, height: photo.height, **framing)
    place(bytes, photo, frame).jpegsave_buffer(Q: QUALITY, strip: true)
  end

  # Puts the photo on its background.
  # @return [Vips::Image]
  def self.place(bytes, photo, frame)
    # ⚠️ libvips makes a photo smaller at the decode, thus the full photo is never in the memory.
    source = if frame.scale < 1
      Vips::Image.thumbnail_buffer(bytes, (photo.width * frame.scale).round.clamp(1..),
                                   height: (photo.height * frame.scale).round.clamp(1..), size: :force)
    else
      Vips::Image.new_from_buffer(bytes, "")
    end
    scale = [ frame.scale, 1.0 ].max

    from_x, to_x = edges(-frame.left / scale, WIDTH / scale, source.width)
    from_y, to_y = edges(-frame.top / scale, HEIGHT / scale, source.height)
    part = source.crop(from_x, from_y, to_x - from_x, to_y - from_y)
    part = part.resize(scale) if scale > 1
    backdrop(bytes).insert(part, (frame.left + from_x * scale).round, (frame.top + from_y * scale).round)
  end
  private_class_method :place

  # @return [Array(Integer, Integer)] The first and the last pixel of the photo that show, on one axis.
  def self.edges(start, length, full)
    first = start.floor.clamp(0, full - 1)
    [ first, ((start + length).ceil + 1).clamp(first + 1, full) ]
  end
  private_class_method :edges

  # @return [Vips::Image] The photo, large enough to fill the image, and blurred.
  def self.backdrop(bytes)
    small = Vips::Image.thumbnail_buffer(bytes, WIDTH / BACKDROP_SCALE, height: HEIGHT / BACKDROP_SCALE, crop: :centre)
    small = small.gaussblur(BLUR.to_f / BACKDROP_SCALE) if BLUR.positive?
    small.resize(BACKDROP_SCALE).cast(:uchar)
  end
  private_class_method :backdrop
end
