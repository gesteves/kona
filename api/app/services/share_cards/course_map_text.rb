# The title and the alt text of the image of a course map. It needs no model: each fact is in the data of
# the map.
module CourseMapText
  LEGS = { "Cycling" => "Bike", "Running" => "Run", "Swimming" => "Swim" }.freeze

  MARKERS = {
    "flag" => "A green dot marks the start, and a checkered flag marks the finish.",
    "dnf" => "A green dot marks the start, and a red dot with a white X marks where it ended with a DNF (did not finish)."
  }.freeze

  module_function

  # @param data [Hash] The data of CourseMapData.
  # @return [String] For example "Ironman 70.3 Boise – Bike course map".
  def title(data) = "#{name(data)} – #{leg(data)} course map"

  # @param data [Hash] The data of CourseMapData.
  # @param settings [CourseMapSettings]
  # @return [String]
  def alt(data, settings)
    date = " on #{Date.parse(data["date"]).strftime('%A, %B %-d, %Y')}" if data["date"]
    world = ", in #{data["world"]}, Zwift" if data["world"]
    [ "Map of the #{leg(data).downcase} course of #{name(data)}#{date}#{world}.", distance(data, settings), MARKERS.fetch(settings["finish"]) ].compact.join(" ")
  end

  # The name of the activity. A leg of a race already has its sport at the end, for example "… – Bike".
  def name(data) = data["title"].delete_suffix(" – #{leg(data)}")

  def leg(data) = LEGS.fetch(data["sport"])

  # @return [String, nil] Nil when the owner hid a part, because the map is then shorter.
  def distance(data, settings)
    value, unit = data["distance"]
    return if value.nil? || settings["hide_first"].positive? || settings["hide_last"].positive?

    "It is #{value} #{ShareCardAltText::UNITS.fetch(unit, unit)} long."
  end

  private_class_method :name, :leg, :distance
end
