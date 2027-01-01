require "time"

# The GPX tracks that a user uploads on the Course maps page of the admin, and their Mapbox
# tilesets.
#
# The code removes the upload after Mapbox has the geometry. Thus the record keeps what a render
# needs from the GPX parse: the bounding box of the track, its two end points, and its sport.
#
# It is not an ApplicationService, because that base class is for HTTP integrations and this class
# makes no network call.
class TrackLibrary
  include JsonRecordLibrary

  # The Redis hash: the field is the track id, and the value is the JSON record. Refer to
  # JsonHashStore.
  REDIS_KEY = "maps:tracks".freeze

  # Holds the coordinates that an upload in the queue still needs. ⚠️ The time is longer than the
  # 24-hour retry of the job, because each attempt reads them.
  PENDING_KEY_PREFIX = "maps:pending:".freeze
  PENDING_TTL = 25.hours

  # This is a limit on growth, and not a retention rule. A track goes away only when the owner
  # deletes it.
  MAX_ENTRIES = 100

  STATUSES = %w[processing ready failed].freeze

  # Stores a new upload after the parse, and holds its coordinates for the job.
  #
  # ⚠️ The coordinates go in their own key, and not in the record or in the arguments of the job.
  # `app` and `worker` are different fly machines, thus the worker cannot read a temporary file
  # from the request. And a track with 9,000 points is a few hundred KB, which is too large for a
  # record that the index page loads in full, and too large for a Sidekiq argument.
  # @param track [GpxTrack] The upload after the parse.
  # @return [String] The track id.
  def stage(track)
    id = track.id

    write(id, {
      "id" => id,
      "title" => track.title,
      "activity_type" => track.activity_type,
      "activity_start" => track.activity_start&.utc&.iso8601,
      "bounds" => track.bounds.transform_keys(&:to_s),
      "start_coord" => track.start_coord,
      "end_coord" => track.end_coord,
      "status" => "processing",
      "uploaded_at" => Time.now.utc.iso8601,
      "settings" => StaticMap.defaults_for(track.start_icon)
    })

    $redis.setex(pending_key(id), PENDING_TTL.to_i, track.coordinates.to_json)
    prune
    id
  end

  # @return [Array<Array<Float>>, nil] The coordinates for a track, or nil after they expired.
  def pending_coordinates(id)
    raw = $redis.get(pending_key(id))
    return nil if raw.blank?

    coordinates = JSON.parse(raw)
    coordinates.is_a?(Array) && coordinates.any? ? coordinates : nil
  rescue JSON::ParserError
    nil
  end

  def discard_pending(id)
    $redis.del(pending_key(id))
  end

  # Replaces the render settings of a track. It keeps only the keys that are settings, thus a form
  # that an attacker makes cannot write other fields into the record.
  # @return [Hash, nil] The updated record, or nil with no such track.
  def update_settings(id, settings)
    record = find(id)
    return nil if record.nil?

    allowed = settings.to_h.stringify_keys.slice(*self.class.setting_keys)
    write(id, record.merge("settings" => (record["settings"] || {}).merge(allowed)))
  end

  # Gives a track the settings that it had at its upload.
  # @return [Hash, nil] The updated record, or nil with no such track.
  def reset_settings(id)
    record = find(id)
    update(id, "settings" => StaticMap.defaults_for(GpxTrack.start_icon_for(record["activity_type"]))) if record
  end

  # @return [Array<String>] All the render-setting keys that the code knows.
  def self.setting_keys
    StaticMap::DEFAULTS.keys
  end

  # Removes a track, and the coordinates that its upload still holds.
  # @return [Boolean] True if the code removed a record.
  def delete(id)
    discard_pending(id)
    super
  end

  private

  def pending_key(id)
    "#{PENDING_KEY_PREFIX}#{id}"
  end

  # Removes the oldest tracks if the library becomes too large. The spam quarantine is different:
  # there is no age limit here, because the owner can render an old track again.
  def prune
    records.prune(max: MAX_ENTRIES, sort_by: ->(record) { record["uploaded_at"].to_s })
  end
end
