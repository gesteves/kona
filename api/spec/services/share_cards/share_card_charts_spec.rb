require "rails_helper"

RSpec.describe ShareCardCharts do
  def chart(kind, streams, **options)
    described_class.build(streams, sport: "Cycling", **options).find { |chart| chart["kind"] == kind }
  end

  it "gives each chart that has data, and starts with the effort and the heart rate" do
    streams = { "time" => (0..600).to_a, "watts" => [ 200 ] * 601, "velocity_smooth" => [ 3.0 ] * 601, "heartrate" => [ 140 ] * 601 }

    ride, run = %w[Cycling Running].map { |sport| described_class.build(streams, sport: sport) }

    expect(ride.pluck("kind")).to eq(%w[power speed heart_rate])
    expect(described_class.defaults(ride)).to eq(%w[power heart_rate])
    expect(run.pluck("kind")).to eq(%w[power pace heart_rate])
    expect(described_class.defaults(run)).to eq(%w[pace heart_rate])
  end

  it "starts a ride with no power meter with its speed" do
    expect(described_class.defaults([ { "kind" => "speed" }, { "kind" => "heart_rate" } ])).to eq(%w[speed heart_rate])
  end

  it "counts the two feet of a run" do
    streams = { "time" => (0..600).to_a, "cadence" => [ 86 ] * 601 }

    expect(described_class.build(streams, sport: "Running").first["values"]).to all(eq(172.0))
    expect(described_class.build(streams, sport: "Cycling").first["values"]).to all(eq(86.0))
    expect(described_class.build(streams, sport: "Swimming")).to eq([])
  end

  it "draws the elevation with no gap in a pause, and not for a flat activity" do
    times = (0..600).to_a + (1200..1800).to_a
    values = chart("elevation", { "time" => times, "altitude" => [ -10 ] * 601 + [ 50 ] * 601 })["values"]

    expect(values).to all(be_between(-10, 50))
    expect(chart("elevation", { "time" => times, "altitude" => [ 5 ] * 1202 })).to be_nil
    expect(chart("elevation", { "time" => times, "altitude" => [ nil ] * 1202 })).to be_nil
  end

  it "leaves out a chart with no data, and gives none with no time" do
    expect(described_class.build({ "time" => [ 0, 60 ], "watts" => [ 0, 0 ] }, sport: "Cycling")).to eq([])
    expect(described_class.build({ "watts" => [ 200 ] }, sport: "Cycling")).to eq([])
  end

  describe "a pause of the recording" do
    # Ten minutes, a pause of ten minutes, and ten minutes.
    let(:streams) do
      times = (0..600).to_a + (1200..1800).to_a
      { "time" => times, "watts" => [ 200 ] * times.size, "heartrate" => [ 140 ] * times.size }
    end

    it "is zero watts" do
      expect(chart("power", streams)["values"][150]).to eq(0)
    end

    # ⚠️ A zero there would be a heart rate that the athlete never had.
    it "is a gap in the heart rate" do
      expect(chart("heart_rate", streams)["values"][150]).to be_nil
    end
  end

  describe "a loss of the heart rate signal" do
    def heart_rate(seconds)
      data = [ 140 ] * 3601
      data.fill(0, 1800, seconds)
      chart("heart_rate", { "time" => (0..3600).to_a, "heartrate" => data })["values"]
    end

    it "gets a straight line when it is short" do
      expect(heart_rate(40)).to all(eq(140.0))
    end

    it "is a gap when it is long" do
      expect(heart_rate(300)).to include(nil)
      expect(heart_rate(300).compact).to all(eq(140.0))
    end
  end

  describe "a pool swim" do
    # Two lengths of 25 m at 1 m/s, a rest, and one length at 1.25 m/s.
    let(:streams) do
      { "time" => (0...120).to_a, "velocity_smooth" => [ 1.0 ] * 50 + [ 0 ] * 30 + [ 1.25 ] * 20 + [ 0 ] * 20 }
    end

    it "is one bar for each set" do
      charts = described_class.build(streams, sport: "Swimming", pool_length: 25)

      expect(charts).to eq([ { "kind" => "sets", "sets" => [ [ 0.0, 50.0, 1.0 ], [ 80.0, 100.0, 1.25 ] ] } ])
    end

    it "is a line in open water" do
      expect(described_class.build(streams, sport: "Swimming").first["kind"]).to eq("pace")
    end
  end
end
