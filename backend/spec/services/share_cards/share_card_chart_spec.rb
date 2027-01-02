require "rails_helper"

RSpec.describe ShareCardChart do
  def svg(chart, sport: "Running", height: 120)
    described_class.new(chart, pace: ShareCardStats.pace_unit(sport, false), duration: 3600).svg(x: 0, y: 0, width: 800, height: height)
  end

  def labels(...) = svg(...).scan(%r{class="label">([^<]+)<}).flatten

  # @return [Array<Float>] The vertical position of each point of the lines.
  def heights(...) = svg(...).scan(/<path d="M([^"]+)" fill="none"/).flatten.flat_map { |path| path.scan(/,([\d.]+)/).flatten.map(&:to_f) }

  it "has three round labels on each axis, and all the values are between them" do
    {
      [ "power", [ 150.0, 187.0 ] ] => %w[0 100 200],
      [ "heart_rate", [ 112.0, 141.0 ] ] => %w[110 130 150],
      [ "heart_rate", [ 68.0, 167.0 ] ] => %w[60 120 180],
      [ "cadence", [ 0.0, 92.0 ] ] => %w[0 50 100],
      [ "elevation", [ -80.0, 40.0 ] ] => %w[-80 -20 40],
      [ "elevation", [ 1210.0, 2890.0 ] ] => %w[1200 2200 3200]
    }.each do |(kind, values), expected|
      [ 120, 500 ].each { |height| expect(labels({ "kind" => kind, "values" => values }, height: height)).to eq(expected) }
    end
  end

  it "puts a stop of a run on the baseline, and does not cut the line" do
    points = heights({ "kind" => "pace", "values" => [ 3.0, 0.0, 3.0 ] })

    expect(points.max).to eq(120.0)
    expect(points.min).to be >= 0
  end

  it "fits the pace axis to the run, and not to its slow start or its stops" do
    run = [ 0.5, 1.5, *[ 1000 / 345.0 ] * 60, *[ 1000 / 271.0 ] * 30, 0.0, *[ 1000 / 345.0 ] * 7 ]
    chart = { "kind" => "pace", "values" => run }

    expect(labels(chart)).to eq(%w[4:30 5:15 6:00])
    expect(heights(chart).first(2)).to eq([ 120.0, 120.0 ])
    expect(heights(chart)).to all(be_between(0, 120))
  end

  it "draws a run with no movement" do
    expect(heights({ "kind" => "pace", "values" => [ 0.01, 0.0, 0.0 ] })).to all(be_finite)
  end

  it "starts the heart rate at a round value that has a label" do
    chart = { "kind" => "heart_rate", "values" => [ 93.0, 150.0, 158.0 ] }

    expect(labels(chart).first.to_i).to be_between(50, 93)
    expect(heights(chart)).to all(be_between(0, 120))
  end

  it "shows a flat course as flat, and an elevation below the sea" do
    expect(heights({ "kind" => "elevation", "values" => [ 10.0, 12.0 ] }).minmax.reduce(:-).abs).to be < 20
    expect(heights({ "kind" => "elevation", "values" => [ -80.0, 40.0 ] })).to all(be_between(0, 120))
  end

  it "uses the units of the athlete" do
    chart = described_class.new({ "kind" => "speed", "values" => [ 10.0 ] * 3 }, pace: {}, duration: 60, imperial: true)

    expect(chart.label).to eq("Speed (mph)")
    expect(chart.svg(x: 0, y: 0, width: 100, height: 150)).to include(">15<", ">30<")
  end

  it "breaks the line at a gap" do
    expect(svg({ "kind" => "heart_rate", "values" => [ 120.0, 125.0, nil, 130.0, 135.0 ] }).scan('fill="none"').size).to eq(2)
  end

  it "draws one bar for each set, and a faster one is higher" do
    result = svg({ "kind" => "sets", "sets" => [ [ 0, 60, 0.8 ], [ 90, 120, 1.0 ] ] }, sport: "Swimming", height: 200)
    tops = result.scan(/V([\d.]+) q0/).flatten.map(&:to_f)

    expect(tops.size).to eq(2)
    expect(tops[1]).to be < tops[0]
  end

  # A constant value must not divide by zero.
  it "draws an activity with one constant value" do
    expect(heights({ "kind" => "heart_rate", "values" => [ 140.0 ] * 3 })).to all(be_finite)
    expect(svg({ "kind" => "sets", "sets" => [ [ 0, 60, 1.0 ] ] }, sport: "Swimming")).not_to include("NaN")
  end
end
