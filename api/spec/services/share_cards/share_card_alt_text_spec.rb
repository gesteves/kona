require "rails_helper"

RSpec.describe ShareCardAltText do
  def alt(changes = {}, settings = {})
    data = share_card_data(changes)
    described_class.build(data, ShareCardSettings.new(data, settings))
  end

  it "says what the card shows" do
    expect(alt).to eq(
      "Boarstone +1. Tempus Fugit in Watopia. Summary of a ride on Saturday, December 26, 2026 at 10:00 AM. Map of the route in Watopia, Zwift. " \
      "Time 2:00:48, average power 212 watts, intensity factor 0.76, training load 116. Charts of power and heart rate over time."
    )
  end

  it "leaves out each part that the owner hid" do
    text = alt({}, "subtitle" => "", "show_map" => "0", "stats" => %w[distance], "charts" => %w[heart_rate])

    expect(text).to eq("Boarstone +1. Summary of a ride on Saturday, December 26, 2026 at 10:00 AM. Distance 72.4 km. Chart of heart rate over time.")
  end

  it "does not name a map when all of the route is hidden" do
    expect(alt({}, "hide_first" => "400000")).not_to include("Map")
  end

  it "names the strokes of an erg" do
    text = alt({ "sport" => "RowErg", "stats" => { "cadence" => [ "28", "spm" ], "pace" => [ "2:18", "/500m" ] } }, "stats" => %w[pace cadence], "charts" => [])

    expect(text).to include("Summary of a RowErg session", "Average pace 2:18 per 500 meters, average stroke rate 28 strokes per minute.")
  end

  # ⚠️ A key with no words here would raise when the owner starts a post.
  it "has words for each stat, each chart, and each sport" do
    expect(described_class::STATS.keys).to match_array(ShareCardStats::KEYS)
    expect(described_class::CHARTS.keys).to match_array(ShareCardCharts::KINDS)
    expect(described_class::SPORTS.keys).to match_array(ShareCardData::SPORTS)
  end

  it "fits the shortest limit of the networks" do
    expect(alt({}, "title" => "a " * 100, "subtitle" => "b " * 100).length).to be <= SocialNetwork::ALT_LIMIT
  end
end
