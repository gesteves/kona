require "rails_helper"

RSpec.describe CourseMapText do
  let(:data) { { "sport" => "Cycling", "date" => "2026-06-14", "title" => "Ironman 70.3 Boise – Bike", "distance" => [ "90.9", "km" ], "world" => nil } }

  def alt(data, **settings) = described_class.alt(data, CourseMapSettings.new(settings))

  it "names the leg one time" do
    expect(described_class.title(data)).to eq("Ironman 70.3 Boise – Bike course map")
    expect(described_class.title(data.merge("sport" => "Running", "title" => "Evening Run"))).to eq("Evening Run – Run course map")
  end

  it "says what the map shows" do
    expect(alt(data)).to eq("Map of the bike course of Ironman 70.3 Boise on Sunday, June 14, 2026. It is 90.9 km long. #{described_class::MARKERS["flag"]}")
    expect(alt(data.merge("world" => "Watopia"))).to include("2026, in Watopia, Zwift.")
  end

  it "mentions a DNF" do
    expect(alt(data, finish: "dnf")).to include("DNF (did not finish)")
    expect(alt(data, finish: "dnf")).not_to include("checkered flag")
  end

  # ⚠️ The map does not show all of that distance.
  it "gives no distance when a part is hidden" do
    expect(alt(data, hide_first: 500)).not_to include("90.9")
  end
end
