require "rails_helper"

RSpec.describe ShareCardStats do
  let(:activity) do
    { moving_time: 7248, elapsed_time: 7300, distance: 72_400, total_elevation_gain: 1402, icu_average_watts: 212,
      icu_weighted_avg_watts: 230, average_cadence: 86.4, calories: 1563,
      icu_intensity: 76.4, icu_training_load: 116, average_heartrate: 146 }
  end

  def build(sport = "Cycling", unit: :metric, **changes)
    described_class.build(activity.merge(changes), sport: sport, unit: unit)
  end

  it "formats each stat in the units of the athlete" do
    expect(build).to include("time" => [ "2:00:48", nil ], "distance" => [ "72.4", "km" ], "climbing" => [ "1,402", "m" ],
                             "power" => [ "212", "W" ], "intensity" => [ "0.76", nil ], "load" => [ "116", nil ])
    expect(build).to include("speed" => [ "36.0", "km/h" ], "normalized_power" => [ "230", "W" ], "cadence" => [ "86", "rpm" ], "calories" => [ "1,563", "kcal" ])
    expect(build(unit: :imperial)).to include("speed" => [ "22.3", "mph" ], "distance" => [ "45.0", "mi" ], "climbing" => [ "4,600", "ft" ])
  end

  it "gives the pace for the unit of the sport" do
    expect(build("Running", moving_time: 3000, distance: 10_000)["pace"]).to eq([ "5:00", "/km" ])
    expect(build("Swimming", moving_time: 2427, distance: 2000)).to include("pace" => [ "2:01", "/100m" ], "distance" => [ "2,000", "m" ])
    expect(build("Swimming", unit: :imperial, moving_time: 2427, distance: 2000)["distance"]).to eq([ "2,187", "yd" ])
  end

  it "gives an erg meters, a pace for 500 m, and strokes, in each unit system" do
    %i[metric imperial].each do |unit|
      stats = build("RowErg", unit: unit, moving_time: 901, elapsed_time: 908, distance: 3255, average_cadence: 28.01)
      expect(stats).to include("distance" => [ "3,255", "m" ], "pace" => [ "2:18", "/500m" ], "cadence" => [ "28", "spm" ])
      expect(stats.keys).not_to include("speed", "climbing")
      expect(described_class.defaults(stats, sport: "RowErg", workout: false)).to eq(%w[time distance pace heart_rate])
    end
  end

  it "gives only the stats that agree with the sport" do
    expect(build).not_to have_key("pace")
    expect(build("Running")).to include("cadence" => [ "173", "spm" ])
    expect(build("Running")).not_to have_key("speed")
    expect(build("Swimming").keys).not_to include("speed", "climbing", "cadence")
  end

  it "uses the elapsed time when the moving time is not possible" do
    expect(build(moving_time: 120, elapsed_time: 1680)["time"]).to eq([ "28:00", nil ])
  end

  it "starts with the stats of the kind of activity" do
    stats = build
    expect(described_class.defaults(stats, sport: "Cycling", workout: true)).to eq(%w[time power intensity load])
    expect(described_class.defaults(stats, sport: "Cycling", workout: false)).to eq(%w[time distance climbing power])
    expect(described_class.defaults(build("Swimming"), sport: "Swimming", workout: true)).to eq(%w[time distance pace heart_rate])
  end

  it "replaces a stat that the activity does not have" do
    stats = build(icu_average_watts: nil)
    expect(described_class.defaults(stats, sport: "Cycling", workout: false)).to eq(%w[time distance climbing heart_rate])
  end
end
