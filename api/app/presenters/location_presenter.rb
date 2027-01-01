# Presents the Location page of the admin: the stored location, the value that replaces it, the
# values that the map starts with, and the upcoming races that the page offers as shortcuts.
#
# The caller gives the coordinate pairs, the place name, and the raw events. Thus the view makes
# no service call.
class LocationPresenter
  # For parse_event_date, thus "upcoming" has the same meaning as in the races widget.
  include EventsHelper

  # The map view when there is no location at the center: the full world, moved to the north, thus
  # the bottom edge does not cut the land.
  WORLD_CENTER = [ 0, 20 ].freeze

  # The number of decimals of a coordinate on the screen, which is approximately 110m. The code
  # stores the value from the pin with no rounding.
  DISPLAY_PRECISION = 3

  # One upcoming race, with only the data that the shortcut list shows and that its button posts.
  Race = Data.define(:title, :place, :date, :latitude, :longitude) do
    # @return [String] For example "Apr 3".
    def on = date.strftime("%b %-d")
  end

  attr_reader :place, :map_token, :map_style, :save_path, :lookup_path

  # @param stored [Array(Float, Float), nil] The coordinates in Redis.
  # @param override [Array(Float, Float), nil] The LOCATION env var, which replaces them.
  # @param place [String, nil] The name that the weather widget would show for this location.
  # @param events [Array<OpenStruct>] All the Contentful events. {#races} selects from them.
  # @param time_zone [String] The IANA timezone that decides which races are ahead.
  # @param map_token [String, nil] The **public** Mapbox token.
  # @param location_zoom [Integer] The zoom for a page with a location.
  # @param world_zoom [Integer] The zoom for a page with no location.
  # @param lookup_path [String] The path where the page finds a staged location. It saves
  #   nothing.
  def initialize(stored:, override:, place:, events:, time_zone:, map_token:, map_style:,
                 location_zoom:, world_zoom:, save_path:, lookup_path:)
    @stored = stored
    @override = override
    @place = place
    @events = events || []
    @time_zone = time_zone
    @map_token = map_token
    @map_style = map_style
    @location_zoom = location_zoom
    @world_zoom = world_zoom
    @save_path = save_path
    @lookup_path = lookup_path
  end

  # @return [Array(Float, Float), nil] The coordinates that apply now: the override first.
  def coordinates
    @override || @stored
  end

  def latitude
    coordinates&.first
  end

  def longitude
    coordinates&.last
  end

  # @return [String, nil] The two coordinates, for the screen.
  def summary
    coordinates&.map { |value| value.round(DISPLAY_PRECISION) }&.join(", ")
  end

  # The heading: the name that the weather widget would show, or the coordinates when the geocode
  # finds no name. This page must not be blank where the widget is blank.
  def heading
    @place.presence || summary || I18n.t("admin.location.empty_heading")
  end

  # The line below the heading at the first render. Nothing can be staged before the page loads, thus a
  # location is always in use.
  #
  # ⚠️ location_map_controller.js writes each later line, and it reads the other
  # `admin.location.status.*` keys through `admin_i18n_data`.
  # @return [String]
  def status = I18n.t("admin.location.status.#{set? ? "saved" : "not_set"}")

  # ⚠️ This is NOT rounded, on purpose, and `summary` is different. It shows the value from the
  # environment, thus you can compare it with the true value there.
  # @return [String, nil] The coordinates that replace the stored ones, for the callout.
  def override_summary
    @override&.join(", ")
  end

  def set?
    coordinates.present?
  end

  # ⚠️ When this is true, a pin still writes to Redis but changes nothing that a widget reads,
  # because Location uses the env var first. The page says so and does not look like it works.
  def overridden?
    @override.present?
  end

  # @return [Boolean] True if the code can render the browser map.
  def configured?
    @map_token.present?
  end

  # @return [Array(Float, Float)] The center of the map, with the longitude first, as Mapbox
  #   needs.
  def center
    set? ? [ longitude, latitude ] : WORLD_CENTER
  end

  def zoom
    set? ? @location_zoom : @world_zoom
  end

  # The races that are ahead, the soonest first. They are the "I'm at this one" shortcuts of the
  # page.
  #
  # ⚠️ This is not EventsHelper#upcoming_races, on purpose. That is the selection of the widget,
  # with a maximum of three or four races, and each confirmed race that is ahead belongs here. The
  # code removes a race with no coordinates, because its button cannot move the map.
  # @return [Array<Race>]
  def races
    @races ||= @events.filter_map { |event| race(event) }.sort_by(&:date)
  end

  private

  # @return [Race, nil] The event as a shortcut, or nil if it is not a shortcut.
  def race(event)
    return unless event.going

    date = parse_event_date(event, @time_zone)
    return if date.nil? || date < today

    coordinates = Location.parse(event.coordinates&.lat, event.coordinates&.lon)
    return if coordinates.nil?

    Race.new(title: event.title, place: event.location, date: date,
             latitude: coordinates.first, longitude: coordinates.last)
  end

  def today
    @today ||= Time.current.in_time_zone(@time_zone).to_date
  end
end
