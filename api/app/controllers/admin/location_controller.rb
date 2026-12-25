module Admin
  # The current location: a map for a pin, an address box, and a shortcut for each upcoming race.
  # All three only stage a location. `create` is the one action that writes, through the same
  # Location.save as the POST /api/location that needs a bearer token.
  class LocationController < BaseController
    # The base map for the selection of a place.
    #
    # ⚠️ This is not MAPBOX_STYLE_URL, on purpose. That variable names the style of a GPX render,
    # which has no streets and no labels, and this page exists to read those.
    MAP_STYLE = "mapbox://styles/mapbox/streets-v12".freeze

    # The zoom levels: near enough to know a neighborhood, or the full world when there is no
    # location at the center.
    LOCATION_ZOOM = 11
    WORLD_ZOOM = 1

    # The seconds that the name of a place can take. It is short because the page is useful with no
    # name, and because one lookup can make two of these calls in one request.
    GEOCODE_TIMEOUT = 4

    # GET /location
    def show
      @location = present
    end

    # GET /location/lookup
    #
    # Finds the location that the page is ready to save: an `address` to geocode, or a pair of
    # coordinates to name. Thus a pin, a race shortcut, or a search shows its name before a save.
    #
    # ⚠️ This must never write. The owner can use it as many times as they want, and the purpose of
    # the Save button is that nothing before it changes what the widgets read.
    def lookup
      coordinates = requested_coordinates
      return head :unprocessable_content if coordinates.nil?

      render json: located(coordinates)
    end

    # POST /location
    #
    # Saves a staged pair of coordinates. It takes coordinates only, on purpose: `lookup` resolves
    # an address first, thus one place decides what a correct location is.
    #
    # It answers with the place and not with a redirect, because the only caller is the fetch of
    # the page, and that fetch changes the heading in place.
    def create
      coordinates = Location.save(params[:latitude], params[:longitude])
      return head :unprocessable_content if coordinates.nil?

      render json: located(coordinates)
    end

    private

    # @return [Hash] The pair that the page uses, and the name of that location.
    def located(coordinates)
      { latitude: coordinates.first, longitude: coordinates.last, **described(coordinates) }
    end

    # ⚠️ A pair of coordinates has the highest importance when one of the two values is available,
    # even when the pair is incorrect. A change to the address for a bad pair would save a place
    # that the caller did not ask for.
    # @return [Array(Float, Float), nil]
    def requested_coordinates
      if params[:latitude].present? || params[:longitude].present?
        Location.parse(params[:latitude], params[:longitude])
      elsif params[:address].present?
        GoogleGeocoder.new(params[:address], timeout: GEOCODE_TIMEOUT).coordinates
      end
    end

    def present
      LocationPresenter.new(
        stored: Location.stored,
        override: Location.override,
        events: Events.new.all,
        time_zone: TimeZoneResolver.default,
        map_token: ENV["MAPBOX_ACCESS_TOKEN"],
        map_style: MAP_STYLE,
        location_zoom: LOCATION_ZOOM,
        world_zoom: WORLD_ZOOM,
        save_path: location_path,
        lookup_path: location_lookup_path,
        **described(Location.override || Location.stored)
      )
    end

    # The place name, as the weather widget makes it. Thus this page is a preview of that name.
    #
    # ⚠️ This uses format_location, as Widgets::WeatherController does. Do not use
    # LocationContext#label: it adds other names ("Current location") that the widget never shows.
    # ⚠️ Do not use GoogleMaps#location: it also gets the timezone and the elevation, and this page
    # needs neither. A failure gives a nil place, thus a GOOGLE_API_KEY with no value leaves the
    # coordinates.
    # @return [Hash] :place, which can be nil.
    def described(coordinates)
      return { place: nil } if coordinates.nil?

      geocoded = GoogleMaps.new(*coordinates, timeout: GEOCODE_TIMEOUT).geocoded
      { place: helpers.format_location(DeepOstruct.wrap(geocoded: geocoded)).presence }
    rescue StandardError => e
      Rails.logger.warn("Location: could not describe #{coordinates.inspect} (#{e.class}: #{e.message})")
      { place: nil }
    end
  end
end
