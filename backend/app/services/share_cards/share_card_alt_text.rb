# The alt text of a share card. It says what the card shows with the settings of the owner, thus a
# hidden map, stat, or chart is not in it. It needs no model: each fact is in the data of the card.
module ShareCardAltText
  SPORTS = { "Cycling" => "ride", "Running" => "run", "Swimming" => "swim",
             ShareCardErg::ROW => "RowErg session", ShareCardErg::SKI => "SkiErg session" }.freeze

  STATS = {
    "time" => "time", "distance" => "distance", "speed" => "average speed", "climbing" => "climbing", "pace" => "average pace",
    "power" => "average power", "normalized_power" => "normalized power", "intensity" => "intensity factor", "load" => "training load",
    "heart_rate" => "average heart rate", "cadence" => "average cadence", "calories" => "calories"
  }.freeze

  CHARTS = { "power" => "power", "pace" => "pace", "sets" => "pace for each set", "speed" => "speed", "heart_rate" => "heart rate",
             "cadence" => "cadence", "elevation" => "elevation" }.freeze

  # The words of each unit. A screen reader reads "/km" or "W" as letters.
  UNITS = {
    "km" => "km", "mi" => "miles", "m" => "meters", "ft" => "feet", "yd" => "yards", "km/h" => "km/h", "mph" => "mph",
    "/km" => "per km", "/mi" => "per mile", "/100m" => "per 100 meters", "/100yd" => "per 100 yards", "/500m" => "per 500 meters", "W" => "watts",
    "bpm" => "beats per minute", "rpm" => "rpm", "spm" => "steps per minute", "kcal" => nil
  }.freeze

  # The words of an erg, which counts strokes.
  STROKE_RATE = "stroke rate".freeze
  STROKES = "strokes per minute".freeze

  module_function

  # @param data [Hash] The card data of ShareCardData.
  # @param settings [ShareCardSettings]
  # @return [String] At most SocialNetwork::ALT_LIMIT characters.
  def build(data, settings)
    [ activity(data), sentence(settings["title"]), sentence(settings["subtitle"]), map(data, settings), stats(data, settings), charts(data, settings) ]
      .compact.join(" ").truncate(SocialNetwork::ALT_LIMIT, separator: " ", omission: "…")
  end

  # @return [String, nil] The text with a period, when it has no other mark at its end.
  def sentence(text)
    return if text.blank?

    text.match?(/[.!?…]\z/) ? text : "#{text}."
  end

  def activity(data)
    date = data["date"] && " on #{Date.parse(data["date"]).strftime('%A, %B %-d, %Y')}"
    date = "#{date} at #{data["start_time"]}" if data["start_time"]
    "Summary of a #{SPORTS.fetch(data["sport"])}#{date}."
  end

  def map(data, settings)
    return if ShareCardRoute.visible(data, settings).empty?

    data["world"] ? "Map of the route in #{data["world"]}, Zwift." : "Map of the route."
  end

  def stats(data, settings)
    parts = settings["stats"].map do |key|
      value, unit = data["stats"][key]
      next "average #{STROKE_RATE} #{value} #{STROKES}" if key == "cadence" && erg?(data)

      [ STATS.fetch(key), value, UNITS.fetch(unit, unit) ].compact.join(" ")
    end
    "#{parts.join(', ').upcase_first}." if parts.any?
  end

  def erg?(data) = ShareCardErg::SPORTS.include?(data["sport"])

  def charts(data, settings)
    names = settings["charts"].map { |kind| kind == "cadence" && erg?(data) ? STROKE_RATE : CHARTS.fetch(kind) }
    "#{'Chart'.pluralize(names.size)} of #{names.to_sentence} over time." if names.any?
  end

  private_class_method :sentence, :activity, :map, :stats, :erg?, :charts
end
