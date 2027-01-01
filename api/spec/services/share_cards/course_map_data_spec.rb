require "rails_helper"

RSpec.describe CourseMapData do
  let(:activity) { { id: "i1", type: "Ride", name: "Zwift - Boise", distance: 3000.0, start_date_local: "2026-06-14T07:00:00" } }
  let(:latlng) { { type: "latlng", data: [ 43.60, 43.61, 43.62 ], data2: [ -116.20, -116.21, -116.22 ] } }
  let(:streams) { [ { type: "time", data: [ 0, 10, 20 ] }, latlng ] }
  let(:intervals) { instance_double(Intervals, activity!: activity, activity_streams: streams, distance_unit: :metric) }

  def build = described_class.new(intervals: intervals).build("i1")

  it "gives the route and the facts of the alt text" do
    data = build
    expect(data).to include("title" => "Boise", "sport" => "Cycling", "date" => "2026-06-14", "distance" => [ "3.0", "km" ], "world" => nil, "zwift_without_map" => false)
    expect(data["route"].size).to eq(3)
    expect(intervals).to have_received(:activity_streams).with("i1", types: %w[time latlng])
  end

  it "says when a Zwift world has no map" do
    activity[:source] = "ZWIFT"
    allow(ZwiftWorld).to receive(:at).and_return(nil)
    expect(build).to include("route" => [], "zwift_without_map" => true)
  end

  it "is not such a world when the activity has no GPS data" do
    activity[:source] = "ZWIFT"
    streams.pop
    expect(build).to include("route" => [], "zwift_without_map" => false)
  end

  # ⚠️ Without this, the page would say that the activity has no GPS data, and keep that for hours.
  it "raises when Intervals.icu gives no streams, and for a type with no map" do
    allow(intervals).to receive(:activity_streams).and_return(nil)
    expect { build }.to raise_error(described_class::NoStreams)
    activity[:type] = "WeightTraining"
    expect { build }.to raise_error(ShareCardData::Unsupported)
  end
end
