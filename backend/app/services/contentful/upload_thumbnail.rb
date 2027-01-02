# The small picture of each file in the "Added this week" list of the Images page. It makes no network
# call, thus it is not an ApplicationService.
#
# ⚠️ It is a copy, and not the thumbnail of StagedUpload: that one is much larger, and it goes away when
# the file is published.
class UploadThumbnail
  KEY_PREFIX = "contentful:thumbnails:".freeze
  TTL = UploadLibrary::MAX_AGE

  # The side of the square in pixels, for a screen with two pixels for each point.
  EDGE = 104

  # @param id [String] The id of the staged file.
  # @param bytes [String] A JPEG.
  # @return [Boolean] False when libvips cannot read the bytes. The list then shows an icon.
  def store(id, bytes)
    require "vips"

    image = Vips::Image.thumbnail_buffer(bytes, EDGE, height: EDGE, crop: :centre)
    $redis.setex(key(id), TTL.to_i, image.jpegsave_buffer(Q: 80, strip: true))
    true
  # ⚠️ LoadError is first: without libvips there is no Vips constant.
  rescue LoadError, Vips::Error => e
    Rails.logger.warn("Media: no thumbnail for #{id} (#{e.class}: #{e.message})")
    false
  end

  # @return [String, nil] The JPEG.
  def fetch(id)
    # ⚠️ redis-rb tags each string UTF-8, and a JPEG with that tag is an invalid string.
    $redis.get(key(id))&.b if StagedUpload.id?(id)
  end

  private

  def key(id) = "#{KEY_PREFIX}#{id}"
end
