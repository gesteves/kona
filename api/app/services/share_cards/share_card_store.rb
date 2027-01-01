require "digest"

# The share cards in Redis: the data of each activity, the settings of the owner, and the PNG and the
# base map of the last renders. `app` and `worker` are different fly machines, thus Redis is the only
# place that both can read.
#
# ⚠️ Each key has a TTL, thus it is in group 2 of "What Redis holds" in CLAUDE.md. The page makes all of
# it again, and only the settings are the work of the owner.
class ShareCardStore
  PREFIX = "share_cards:".freeze

  LAST_KEY = "#{PREFIX}last".freeze
  LAST_SETTINGS = %w[style format].freeze

  ACTIVITY_TTL = 6.hours
  SETTINGS_TTL = 90.days
  IMAGE_TTL = 10.minutes
  BASEMAP_TTL = 1.hour
  THUMBNAIL_TTL = 7.days
  # An activity with no map must not start a job at each load of the Home page.
  THUMBNAIL_FAILURE_TTL = 10.minutes

  # A job that stops with no trace must not leave the page at "processing" for all time.
  PROCESSING_TTL = 3.minutes
  # A failed render says so to the request that waits, and then the next request tries again.
  FAILURE_TTL = 5.seconds

  IMAGE_FAILED = "failed".freeze

  # Marks an activity as in progress, one time only.
  # @return [Boolean] True when this call made the mark, and the caller must then start the job.
  def claim(id)
    $redis.set(key("activity", id), { "status" => "processing" }.to_json, nx: true, ex: PROCESSING_TTL.to_i) ? true : false
  end

  # @return [Hash] "status" is "processing", "ready", "failed", or nil with no record. A ready record
  #   has "data", and a failed one has "error".
  def activity(id) = read_json(key("activity", id))

  # @return [Hash, nil] The card data, or nil when it is not ready.
  def data(id) = activity(id)["data"]

  def ready(id, data) = write_json(key("activity", id), { "status" => "ready", "data" => data }, ACTIVITY_TTL)

  # @param error [String] The name of a translation below `admin.share_cards.errors`.
  def failed(id, error) = write_json(key("activity", id), { "status" => "failed", "error" => error }, ACTIVITY_TTL)

  # Removes the data of an activity, thus the next visit gets it again. The settings stay.
  def forget(id) = $redis.del(key("activity", id))

  # Removes the data, the settings, and the workout summary, thus the card starts again.
  def reset(id) = $redis.del(key("activity", id), key("settings", id))

  # @return [Hash] The settings that the owner changed. A card with no saved settings starts with the last
  #   style and format. ⚠️ A card with saved settings does not, because its image would change.
  def settings(id) = read_json(key("settings", id))["settings"] || read_json(LAST_KEY)

  # Keeps the style and the format that the owner selected, for the next card.
  # @param choices [Hash] Some of LAST_SETTINGS.
  def remember(choices)
    write_json(LAST_KEY, read_json(LAST_KEY).merge(choices.slice(*LAST_SETTINGS)), SETTINGS_TTL)
  end

  # @return [Boolean] True when the owner changed the card.
  def saved?(id) = read_json(key("settings", id)).key?("settings")

  # @return [String, nil] The workout summary that Claude wrote.
  def summary(id) = read_json(key("settings", id))["summary"]

  def save_settings(id, settings) = merge(id, "settings" => settings)

  def save_summary(id, summary) = merge(id, "summary" => summary)

  # @return [String] The key of one render. Another value of an input gives another key.
  def image_key(data, settings, format)
    Digest::SHA256.hexdigest([ data, settings.sort.to_h, format ].to_json)
  end

  # @return [String, Symbol, nil] The PNG, :failed, or nil when no job made it yet.
  def image(image_key)
    bytes = $redis.get(key("image", image_key))
    return if bytes.nil?

    bytes == IMAGE_FAILED ? :failed : bytes.b
  end

  def save_image(image_key, png, ttl: IMAGE_TTL) = $redis.setex(key("image", image_key), ttl.to_i, png)

  def fail_image(image_key) = $redis.setex(key("image", image_key), FAILURE_TTL.to_i, IMAGE_FAILED)

  # The map of an activity on the Home page.
  # @return [String, Symbol, nil] The JPEG, :failed, or nil when no job made it yet.
  def thumbnail(id)
    bytes = $redis.get(key("thumbnail", id))
    return if bytes.nil?

    bytes == IMAGE_FAILED ? :failed : bytes.b
  end

  def save_thumbnail(id, jpeg) = $redis.setex(key("thumbnail", id), THUMBNAIL_TTL.to_i, jpeg)

  def fail_thumbnail(id) = $redis.setex(key("thumbnail", id), THUMBNAIL_FAILURE_TTL.to_i, IMAGE_FAILED)

  # Records the last image that the page asked for, in each slot: one for each format, and one for the
  # map of each format.
  def want_image(id, slot, image_key) = $redis.setex(key("wanted", "#{id}:#{slot}"), IMAGE_TTL.to_i, image_key)

  # @return [Boolean] False when a later edit replaced this image. No page then shows it.
  def image_wanted?(id, slot, image_key) = $redis.get(key("wanted", "#{id}:#{slot}")) == image_key

  # The base map of a render. It stays for an hour, thus an edit of the title gets no new map.
  # @param parts [Array<#to_s>] The things that decide the map. ⚠️ Give no access token.
  # @yieldreturn [String] The bytes of the image.
  # @return [String]
  def basemap(*parts)
    name = key("basemap", Digest::SHA256.hexdigest(parts.join("\x00")))
    $redis.get(name)&.b || yield.tap { |bytes| $redis.setex(name, BASEMAP_TTL.to_i, bytes) }
  end

  private

  def key(kind, id) = "#{self.class::PREFIX}#{kind}:#{id}"

  def merge(id, change)
    name = key("settings", id)
    write_json(name, read_json(name).merge(change), SETTINGS_TTL)
  end

  def read_json(name)
    raw = $redis.get(name)
    raw.present? ? JSON.parse(raw) : {}
  rescue JSON::ParserError
    {}
  end

  def write_json(name, value, ttl) = $redis.setex(name, ttl.to_i, value.to_json)
end
