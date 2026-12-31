require "rails_helper"

RSpec.describe ShareCardErg do
  def row(name, **changes) = { type: "Rowing", source: "CONCEPT2", trainer: true, name: name }.merge(changes)

  it "knows an erg, and not a row on the water or a ski on snow" do
    expect(described_class.sport(row("Row"))).to eq("RowErg")
    expect(described_class.sport(type: "VirtualRow")).to eq("RowErg")
    expect(described_class.sport(type: "VirtualSki")).to eq("SkiErg")
    [ "Rowing", "NordicSki", "Ride", nil ].each { |type| expect(described_class.sport(type: type)).to be_nil }
  end

  it "gives a title for a name of the logbook only" do
    expect(described_class.title(row("15:07 row"))).to eq("RowErg")
    expect(described_class.title(row("v3:00/2:00r...6 SkiErg", type: "VirtualSki"))).to eq("SkiErg Intervals")
    expect(described_class.title(row("Easy 5k row"))).to be_nil
    expect(described_class.title(type: "Run", name: "15:07 row")).to be_nil
  end

  it "describes a session with one part, or with intervals that are the same" do
    {
      "15:07 row" => "15-min row", "2000m row" => "2,000-m row", "100 cal row" => "100-cal row",
      "4x3:00/2:30r row" => "4×3-min intervals with 2:30 recoveries", "5x500m/1:30r row" => "5×500-m intervals with 90-sec recoveries", "8x:20/:10r row" => "8×20-sec intervals with 10-sec recoveries"
    }.each { |name, words| expect(described_class.description(row(name))).to eq(words) }
    expect(described_class.description(row("5:14 SkiErg", type: "VirtualSki"))).to eq("5-min ski")
    expect(described_class.description(row("Easy 5k row"))).to be_nil
  end

  describe "intervals that can be different" do
    it "uses the first interval when the full time agrees, with the last rest or without it" do
      [ 1799, 1680 ].each do |elapsed|
        expect(described_class.description(row("v3:00/2:00r...6 row", elapsed_time: elapsed))).to eq("6×3-min intervals with 2-min recoveries")
      end
    end

    it "reads the intervals from the pauses" do
      times = [ *0..59, *180..299, *420..599 ]
      expect(described_class.description(row("v1:00/2:00r...3 row", elapsed_time: 600), times: times)).to eq("1-2-3-min intervals with 2-min recoveries")

      times = [ *0..59, *180..269 ]
      expect(described_class.description(row("v1:00/2:00r...2 row", elapsed_time: 270), times: times)).to eq("60-90-sec intervals with 2-min recoveries")
    end

    it "gives only the number of intervals when the data does not show them" do
      expect(described_class.description(row("v1:00/2:00r...5 row", elapsed_time: 1380), times: [ *0..1380 ])).to eq("5 intervals with 2-min recoveries")
      expect(described_class.description(row("v500m/2:00r...4 row", elapsed_time: 900))).to eq("4 intervals with 2-min recoveries")
    end
  end

  describe ".clean" do
    let(:series) { { "time" => [ 0, 2, 4, 6, 8, 60 ], "cadence" => [ 30, 30, 248, 32, 30, 30 ], "watts" => [ 175, 175, 175, 175, 175, 0 ], "velocity_smooth" => [ 4, 4, 4, 9, 4, 4 ] } }

    it "removes the errors of the monitor, and fills the time between two strokes" do
      result = described_class.clean(series, row("15:07 row"))

      expect(result["time"]).to eq([ *0..8, 60 ])
      expect(result["cadence"].max).to eq(32)
      expect(result["velocity_smooth"].first(9)).to all(be_within(0.01).of(3.97))
      expect(result["velocity_smooth"].last).to eq(0)
    end

    it "keeps the speed of a different device" do
      expect(described_class.clean(series, row("Row", source: "GARMIN_CONNECT"))["velocity_smooth"]).to include(9)
    end

    it "accepts an activity with no streams" do
      expect(described_class.clean({}, row("Row"))).to eq({})
    end
  end

  it "gives the average power with no pause" do
    expect(described_class.average_watts("time" => [ 0, 1, 2, 60 ], "watts" => [ 0, 100, 200, 900 ])).to eq(150)
    expect(described_class.average_watts("time" => [ 0, 1 ])).to be_nil
  end
end
