# The current geographic location, for the timezone lookup and, later, for the weather, the
# elevation, and more. The location comes from the LOCATION env var, if that var has a correct
# value. In all other conditions it comes from Redis, where the POST /api/location endpoint, which
# needs a bearer token, and the Location page of the admin write it.
class Location
  attr_reader :latitude, :longitude
  LOCATION_CACHE_KEY = "location:current"
  # The name of the stored location, for the nav of the admin.
  NAME_CACHE_KEY = "location:name"
  NAME_CACHE_TTL = 1.year

  def initialize
    @latitude, @longitude = self.class.override || self.class.stored
  end

  # The IANA timezone id of this location. The widgets, the stats of Intervals.icu, the Whoop webhook,
  # and the activity description all read it, thus a trip changes each one at the same time.
  # @return [String] It is never nil: with no coordinates, or when the geocode fails, it gives
  #   TimeZoneResolver.default.
  def time_zone
    TimeZoneResolver.call(latitude, longitude)
  rescue StandardError => e
    ErrorReporter.report_upstream(e, service: "GoogleMaps", context: "Location#time_zone")
    TimeZoneResolver.default
  end

  # @return [Boolean] True if the two coordinates are available and in the correct range.
  def self.valid_coordinates?(latitude, longitude)
    return false if latitude.blank? || longitude.blank?
    return false if latitude < -90 || latitude > 90
    return false if longitude < -180 || longitude > 180
    true
  end

  # Parses and checks a pair of coordinates from each source: form fields, query parameters, or the
  # two parts of a stored string.
  #
  # ⚠️ It parses with Float(), and not with to_f. to_f changes text that it cannot parse into 0.0,
  # which is a correct coordinate. Thus a typing error would give the point at 0, 0 with no message,
  # and the code would not refuse it.
  # @return [Array(Float, Float), nil] The pair, or nil if one of the two values is incorrect.
  def self.parse(latitude, longitude)
    latitude = Float(latitude, exception: false)
    longitude = Float(longitude, exception: false)
    return unless valid_coordinates?(latitude, longitude)

    [ latitude, longitude ]
  end

  # Parses a "latitude,longitude" string.
  # @return [Array(Float, Float), nil]
  def self.parse_pair(location)
    latitude, longitude = location&.split(",")
    parse(latitude, longitude)
  end

  # The LOCATION env var, which replaces each stored value.
  # @return [Array(Float, Float), nil]
  def self.override
    parse_pair(ENV["LOCATION"])
  end

  # The stored location. This ignores the env var.
  # @return [Array(Float, Float), nil]
  def self.stored
    parse_pair($redis.get(LOCATION_CACHE_KEY))
  end

  # Parses a pair of coordinates and, when it is correct, stores it as the current location. The
  # two write endpoints call this, thus they cannot differ in their check or in their write.
  # @return [Array(Float, Float), nil] The stored pair, or nil for a pair that is incorrect.
  def self.save(latitude, longitude)
    coordinates = parse(latitude, longitude)
    return if coordinates.nil?

    store(*coordinates)
    coordinates
  end

  # Stores a pair of coordinates as the current location and sends it to Intervals.icu.
  #
  # ⚠️ Write to Redis first, then add the job. The widgets read the stored value, thus it must not
  # wait for a problem in the geocoder. You can do the sync more than one time, thus its Sidekiq
  # retries are safe.
  def self.store(latitude, longitude)
    $redis.set(LOCATION_CACHE_KEY, "#{latitude},#{longitude}")
    LocationSyncJob.perform_async(latitude, longitude)
  end

  # Stores the name of a pair of coordinates. LocationSync calls this, because it has the answer of
  # the geocoder.
  # @param name [String, nil] The name of the place. A blank name stores nothing.
  # @return [void]
  def self.store_name(latitude, longitude, name)
    return if name.blank?

    value = { coordinates: [ latitude, longitude ], name: name }.to_json
    $redis.set(NAME_CACHE_KEY, value, ex: NAME_CACHE_TTL.to_i)
  end

  # The name of the stored location. It makes no request.
  #
  # ⚠️ The name goes into the store after the coordinates do. Thus the code compares the two pairs,
  # and it never gives the name of the previous location.
  # @return [String, nil] The name, or nil when it is not known or when LOCATION replaces the
  #   stored location.
  def self.stored_name
    return if override

    value = $redis.get(NAME_CACHE_KEY)
    return if value.blank?

    entry = JSON.parse(value)
    entry["name"] if entry["coordinates"] == stored
  rescue JSON::ParserError
    nil
  end

  private_class_method :parse_pair
end
