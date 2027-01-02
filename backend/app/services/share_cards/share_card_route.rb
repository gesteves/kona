# The route of a share card, as points of [ latitude, longitude, meters from the start ].
#
# ⚠️ The trim is a privacy control: Intervals.icu gives the full track and ignores the privacy zones
# of the athlete. A hidden part must not reach the renderer, thus the map cannot show it and its frame
# cannot suggest it.
module ShareCardRoute
  # The most points that a card keeps. A map is 1080px wide, thus more points change nothing.
  MAX_POINTS = 2000

  module_function

  # @param streams [Array<Hash>] The `latlng` and `time` streams of Intervals.icu.
  # @return [Array<Array(Float, Float, Float)>] It is empty for an activity with no GPS data.
  def build(streams)
    points = ActivityDescription::Track.new(streams).points
    return [] if points.size < 2

    step = (points.size / MAX_POINTS.to_f).ceil
    kept = points.each_slice(step).map(&:first)
    kept << points.last unless kept.last.equal?(points.last)
    kept.map { |point| [ point[:latitude].round(6), point[:longitude].round(6), point[:meters].round(1) ] }
  end

  # @param data [Hash] The card data of ShareCardData.
  # @param settings [ShareCardSettings]
  # @return [Array] The part of the route that the card shows. It is empty when the card has no map.
  def visible(data, settings)
    settings["show_map"] ? shown(data, settings) : []
  end

  # @param data [Hash] The data of ShareCardData or of CourseMapData.
  # @param settings [ShareCardSettings, CourseMapSettings]
  # @return [Array] The route with no hidden part.
  def shown(data, settings)
    # The hidden distances are in feet for an athlete with imperial units.
    units = data["unit"] == "imperial" ? ShareCardStats::FEET_PER_METER : 1
    trim(data["route"], first: settings["hide_first"] / units, last: settings["hide_last"] / units)
  end

  # Removes the start and the end of a route. The cut is at the exact distance, between two points.
  # A lap that goes past the start again stays: this measures the distance along the route.
  # @param first [Numeric] The meters to remove at the start.
  # @param last [Numeric] The meters to remove at the end.
  # @return [Array<Array(Float, Float, Float)>] It is empty when nothing stays.
  def trim(route, first: 0, last: 0)
    return [] if route.size < 2

    from = [ first.to_f, 0 ].max
    to = route.last[2] - [ last.to_f, 0 ].max
    return [] if from >= to
    return route if from.zero? && to == route.last[2]

    inside = route.select { |point| point[2] > from && point[2] < to }
    [ at(route, from), *inside, at(route, to) ]
  end

  # @return [Array(Float, Float, Float)] The point at a distance along the route.
  def at(route, meters)
    index = route.index { |point| point[2] >= meters } || route.size - 1
    after = route[index]
    before = route[[ index - 1, 0 ].max]
    span = after[2] - before[2]
    share = span.positive? ? (meters - before[2]) / span : 0
    [ before[0] + (after[0] - before[0]) * share, before[1] + (after[1] - before[1]) * share, meters ]
  end

  private_class_method :at
end
