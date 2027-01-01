require "rails_helper"

RSpec.describe ShareCardSettings do
  def settings(given = {}) = described_class.new(share_card_data, given)

  it "starts from the values of the activity" do
    expect(settings.to_h).to include("title" => "Boarstone +1", "subtitle" => "Tempus Fugit in Watopia", "show_map" => true,
                                     "stats" => %w[time power intensity load], "charts" => %w[power heart_rate])
    expect(settings.changes).to eq({})
  end

  it "reads the strings of a form, and keeps only what changed" do
    changes = settings("title" => " My  ride ", "hide_first" => "150", "charts" => [ "", "power" ], "show_map" => "1").changes

    expect(changes).to eq("title" => "My ride", "hide_first" => 150.0, "charts" => %w[power])
  end

  it "selects the dark map with the dark style, until the owner selects a different one" do
    dark = "mapbox://styles/mapbox/dark-v11"

    expect(settings("style" => "dark").to_h).to include("map_style" => dark, "format" => "story")
    expect(settings("style" => "dark", "map_style" => dark).changes).to eq("style" => "dark")
    expect(settings("style" => "dark", "map_style" => StaticMap::DEFAULT_STYLE_URL).changes).to eq("style" => "dark", "map_style" => StaticMap::DEFAULT_STYLE_URL)
    expect(settings("style" => "x", "format" => "../x").changes).to eq({})
  end

  it "has no maximum of stats in the stats format, and its image uses only them and the style" do
    keys = %w[time distance climbing power intensity load]
    given = settings("format" => "stats", "style" => "dark", "stats" => keys)

    expect(given["stats"]).to eq(keys)
    expect(given.for_format("stats")).to eq("format" => "stats", "style" => "dark", "stats" => keys)
    expect(given.for_format("stats_row")).to eq("format" => "stats_row", "style" => "dark", "stats" => keys)
    expect(given.for_format("post")["stats"]).to eq(keys.first(4))
    expect(settings("format" => "stats")["stats"]).to eq(settings["stats"])
  end

  it "keeps the position of the map apart for each format" do
    given = settings("story_x" => "12.5", "story_zoom" => "0.5")

    expect(given.view("story")).to eq(zoom: 0.5, x: 12.5, y: 0.0)
    expect(given.view("post")).to eq(zoom: 0.0, x: 0.0, y: 0.0)
    expect(given.for_format("post")).to eq(settings.for_format("post"))
    expect(given.for_format("story")).to include("story_x" => 12.5, "title" => "Boarstone +1")
  end

  it "does not make the square card again after a change of the map, because it has no map" do
    given = settings("hide_first" => "150", "route_color" => "#123456", "wide_x" => "9", "post_x" => "9")

    expect(given.for_format("square")).to eq(settings.for_format("square"))
    expect(given.for_format("square")).to include("title" => "Boarstone +1", "show_map" => false)
  end

  it "lets the owner remove the subtitle, but not the title" do
    expect(settings("title" => " ", "subtitle" => "").to_h).to include("title" => "Boarstone +1", "subtitle" => "")
  end

  it "keeps the stats and the charts in the order of the owner, up to the maximum, and only those with data" do
    given = settings("stats" => %w[load calories climbing distance time power], "charts" => %w[elevation heart_rate power])

    expect(given.to_h).to include("stats" => %w[load climbing distance time], "charts" => %w[heart_rate power])
  end

  it "lets the owner turn all of them off" do
    expect(settings("stats" => [ "" ], "charts" => [ "" ]).to_h).to include("stats" => [], "charts" => [])
  end

  # ⚠️ These values go into an SVG and into a request URL.
  it "refuses a value that is not safe" do
    bad = settings("route_color" => %(red"/><script>), "map_style" => "mapbox://styles/../../evil", "hide_first" => "-5",
                   "hide_last" => "NaN", "route_width" => "9999", "story_zoom" => "abc", "story_x" => "99999", "post_y" => "Infinity", "other" => "x")

    expect(bad.to_h).to include("route_color" => "#bf0222", "map_style" => StaticMap::DEFAULT_STYLE_URL, "hide_first" => 0.0,
                                "hide_last" => 0.0, "route_width" => 24.0, "story_zoom" => 0.0, "story_x" => 3000.0, "post_y" => 0.0)
    expect(bad.to_h).not_to have_key("other")
  end
end
