# The data of a share card, as ShareCardData gives it, for each spec that needs a card.
module ShareCardDataHelpers
  # @param changes [Hash] The values to replace, with string keys.
  # @return [Hash] The data of a Zwift ride that is a workout.
  def share_card_data(changes = {})
    {
      "id" => "i1", "sport" => "Cycling", "unit" => "metric", "date" => "2026-12-26", "start_time" => "10:00 AM",
      "title" => "Boarstone +1", "subtitle" => "Tempus Fugit in Watopia", "workout" => true, "planned" => nil,
      "stats" => { "time" => [ "2:00:48", nil ], "distance" => [ "72.4", "km" ], "climbing" => [ "402", "m" ],
                   "power" => [ "212", "W" ], "intensity" => [ "0.76", nil ], "load" => [ "116", nil ] },
      "charts" => [
        { "kind" => "power", "values" => Array.new(300) { |n| 200.0 + n % 20 } },
        { "kind" => "heart_rate", "values" => Array.new(300) { |n| 120.0 + n / 10 } }
      ],
      "duration" => 7248,
      # About 1.1 km between two points.
      "route" => Array.new(11) { |n| [ (-11.66 + n * 0.001).round(3), (166.95 + n * 0.001).round(3), n * 1000.0 ] },
      "world" => "Watopia"
    }.merge(changes)
  end
end

RSpec.configure do |config|
  config.include ShareCardDataHelpers
end
