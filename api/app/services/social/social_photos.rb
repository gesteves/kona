# The photos of a draft on the Social media page, between the upload and the post.
#
# Each photo goes into its own Redis key, as the coordinates of a course-map upload do. `app` and
# `worker` are different fly machines, thus a temporary file of the request is not there for the
# job, and a photo is as much as 2MB, which is too large for a Sidekiq argument.
#
# It is not an ApplicationService, because it makes no network call.
#
# ⚠️ One key for each photo, with a TTL, on purpose. `JsonHashStore` keeps its records in one hash
# with no TTL, and a photo must go away by itself: a draft that the owner never posts must not
# keep 20MB for all time. Thus these keys are in group 2 of "What Redis holds", and `volatile-lru`
# can remove one at the memory cap. The job then fails that post permanently and reports it.
class SocialPhotos
  include ExpiringKeyStore

  KEY_PREFIX = "social:photo:".freeze

  # How long a photo stays before the owner posts the draft. `Admin::SocialController` makes it
  # longer at the submit, thus a scheduled post keeps its photos through the retry window.
  DRAFT_TTL = 24.hours

  # The salt of the key that signs a public URL.
  SIGNATURE_SALT = "social photo url".freeze

  # The shape of a signature, which `.signature` makes.
  SIGNATURE_PATTERN = /\A\h{64}\z/

  # The public URL of a photo, for a network that GETs the image itself (Threads and Instagram).
  #
  # ⚠️ It is on the PUBLIC API host, because Meta cannot pass the bot protection of the admin host.
  # The signature is the permission, and the TTL of the photo ends the URL.
  # @raise [PermanentError] When `API_HOST` is blank. Meta cannot GET a local URL.
  def self.public_url(id)
    host = ENV["API_HOST"].presence
    raise PermanentError, "API_HOST is blank, thus Meta cannot get the photo" if host.nil?

    "https://#{host}/api/social-photos/#{id}/#{signature(id)}"
  end

  # @return [String] The HMAC of the id, in hex.
  def self.signature(id)
    key = Rails.application.key_generator.generate_key(SIGNATURE_SALT, 32)
    OpenSSL::HMAC.hexdigest("SHA256", key, id.to_s)
  end

  # @return [Boolean] True when the signature is the one that `.public_url` gives for that id.
  def self.valid_signature?(id, signature)
    id?(id) && signature.is_a?(String) && signature.match?(SIGNATURE_PATTERN) &&
      ActiveSupport::SecurityUtils.secure_compare(signature, signature(id))
  end

  # Keeps one prepared photo.
  # @param image [String] The JPEG bytes.
  # @param alt [String, nil] The alt text of a photo that another page of the admin made. The form of
  #   the composer holds the alt text of each other photo.
  # @return [String] The id.
  def store(image:, width:, height:, alt: nil)
    write_new(DRAFT_TTL, { "image" => image, "width" => width.to_i, "height" => height.to_i, "alt" => alt }.compact)
  end

  # @return [String] The alt text that `store` got. It is empty for a photo with none.
  def alt(id) = self.class.id?(id) ? $redis.hget(key_for(id), "alt").to_s : ""

  # @return [Hash, nil] `{ image:, width:, height: }`, or nil when the photo is absent.
  def fetch(id)
    return nil unless self.class.id?(id)

    image, width, height = $redis.hmget(key_for(id), "image", "width", "height")
    return nil if image.blank?

    # ⚠️ redis-rb tags each string UTF-8. A JPEG with that tag is an invalid string, and a later
    # step that reads it as text raises.
    { image: image.b, width: width.to_i, height: height.to_i }
  end

  # Gives each photo a new TTL, for a post that waits.
  def keep(ids, seconds)
    ids.select { |id| self.class.id?(id) }.each { |id| $redis.expire(key_for(id), seconds.to_i) }
  end
end
