require "rails_helper"

RSpec.describe ShareCardData do
  let(:activity) do
    { id: "i1", type: "VirtualRide", source: "ZWIFT", name: "Zwift - TrainerRoad: Boarstone +1", start_date_local: "2026-12-26T10:00:00",
      moving_time: 7200, elapsed_time: 7200, distance: 70_000, Location: "Tempus Fugit in Watopia" }
  end
  let(:streams) do
    [ { type: "time", data: [ 0, 60, 120 ] }, { type: "watts", data: [ 200, 210, 220 ] },
      { type: "latlng", data: latitudes, data2: longitudes } ]
  end
  let(:latitudes) { [ -11.65, -11.64, -11.63 ] }
  let(:longitudes) { [ 166.95, 166.96, 166.97 ] }
  let(:intervals) { instance_double(Intervals, activity!: activity, activity_streams: streams, distance_unit: :metric) }
  let(:planned) { nil }
  let(:planned_workout) { instance_double(ActivityDescription::PlannedWorkout, find: planned, completed?: true) }

  def build = described_class.new(intervals: intervals, planned_workout: planned_workout).build("i1")

  def stub_location(label)
    allow(LocationContext).to receive(:new).and_return(instance_double(LocationContext, label: label))
  end

  it "gives the data of a Zwift workout, and it survives JSON" do
    data = build

    expect(data).to include("title" => "TrainerRoad: Boarstone +1", "subtitle" => "Indoor ride · Zwift · Tempus Fugit in Watopia", "world" => "Watopia",
                            "workout" => true, "date" => "2026-12-26", "start_time" => "10:00 AM", "duration" => 120)
    expect(data["route"].size).to eq(3)
    expect(JSON.parse(data.to_json)).to eq(data)
  end

  it "removes the prefix of each app from the title, and keeps TrainerRoad" do
    {
      "Zwift - Intervals icu: Threshold Run" => "Threshold Run",
      "Zwift - Intervals.icu: Long Run: Hills" => "Long Run: Hills",
      "Intervals icu: Threshold Run" => "Threshold Run",
      "Zwift - Stride: Tempo" => "Tempo",
      "Zwift - : Treadmill Medley" => "Treadmill Medley",
      "Rouvy - TrainerRoad: Gabriel" => "TrainerRoad: Gabriel",
      "Zwift - TrainerRoad: Gabriel" => "TrainerRoad: Gabriel",
      "Zwift - Group Ride: Stage 3" => "Group Ride: Stage 3"
    }.each { |name, title| expect(described_class.title(name: name)).to eq(title) }
  end

  it "applies the typography of the site to the title" do
    expect(described_class.title(name: '"The Comb" Workout')).to eq("“The Comb” Workout")
    expect(described_class.title(name: "Rock 'n' Roll & Coffee")).to include("&").and(satisfy { |title| !title.include?("&amp;") })
    expect(described_class.title(name: nil)).to eq("")
  end

  it "gives the world alone when the title has the route, with an apostrophe" do
    activity.merge!(name: "Zwift - Surrey's Loop in Watopia", Location: "Surrey's Loop in Watopia")
    expect(build).to include("title" => "Surrey’s Loop in Watopia", "subtitle" => "Indoor ride · Zwift · Watopia")
  end

  it "moves a run in London to the road, and not a ride" do
    latitudes.replace([ 51.5 ] * 3)
    longitudes.replace([ -0.12, -0.121, -0.122 ])
    expect(build["route"].first.first).to eq(51.5)

    activity[:type] = "VirtualRun"
    expect(build["route"].first.first).to be_within(0.00001).of(51.49926)
  end

  it "gives the data of a session on an erg" do
    activity.merge!(type: "Rowing", source: "CONCEPT2", trainer: true, name: "0:20 row", Location: nil, distance: 80, moving_time: 20, elapsed_time: 20)
    streams.replace([ { type: "time", data: [ 0, 10, 20 ] }, { type: "watts", data: [ 0, 100, 200 ] } ])

    data = build
    expect(data).to include("sport" => "RowErg", "title" => "RowErg", "subtitle" => "20-sec row", "duration" => 20, "route" => [], "workout" => false)
    expect(data["stats"]).to include("power" => [ "105", "W" ], "pace" => [ "2:05", "/500m" ])
    expect(data["charts"].pluck("kind")).to eq(%w[power pace])
    expect(JSON.parse(data.to_json)).to eq(data)
  end

  it "gives the time of the start in the time of the athlete" do
    activity[:start_date_local] = "2026-12-26T17:05:09"
    expect(build["start_time"]).to eq("5:05 PM")

    activity[:start_date_local] = "2026-12-26T00:30:00"
    expect(build["start_time"]).to eq("12:30 AM")

    activity[:start_date_local] = nil
    expect(build).to include("start_time" => nil, "date" => nil)
  end

  it "uses the world when the title already has the route, or when there is no route" do
    activity[:name] = "Zwift - Tempus Fugit in Watopia"
    expect(build["subtitle"]).to eq("Indoor ride · Zwift · Watopia")

    activity.merge!(name: "Ride", Location: nil)
    expect(build["subtitle"]).to eq("Indoor ride · Zwift · Watopia")
  end

  it "gets the world from the Location when no map has the coordinates" do
    activity.merge!(name: "Zwift - Three Laps in Reverse in Atlantis", Location: "Three Laps in Reverse in Atlantis")
    latitudes.map!(&:abs)

    expect(build).to include("subtitle" => "Indoor ride · Zwift · Atlantis", "world" => nil)
  end

  it "knows a Zwift activity that came through a different service" do
    activity.merge!(source: "DROPBOX", device_name: "ZWIFT", Location: nil)
    expect(build).to include("subtitle" => "Indoor ride · Zwift · Watopia", "world" => "Watopia")
  end

  context "with an outdoor ride" do
    before { activity.merge!(type: "Ride", source: "GARMIN_CONNECT", name: "Morning Ride", Location: nil) }

    it "uses the location of the start" do
      stub_location("Richland, Washington")
      expect(build).to include("subtitle" => "Ride · Richland, Washington", "world" => nil, "workout" => false)
    end

    it "uses the Location field before Google Maps" do
      expect(LocationContext).not_to receive(:new)
      activity[:Location] = "Portland, Oregon"
      expect(build["subtitle"]).to eq("Ride · Portland, Oregon")
    end

    it "has only the sport when the location is not known, or when Google Maps fails" do
      stub_location(LocationContext::DEFAULT_LABEL)
      expect(build["subtitle"]).to eq("Ride")

      allow(LocationContext).to receive(:new).and_raise(SocketError)
      expect(build["subtitle"]).to eq("Ride")
    end
  end

  context "with a planned workout" do
    let(:planned) { { name: "Boarstone +1", description: "2 hours at 75%" } }

    it "gives its description when the athlete completed it" do
      expect(build["planned"]).to eq("2 hours at 75%")

      allow(planned_workout).to receive(:completed?).and_return(false)
      expect(build["planned"]).to be_nil
    end

    it "is never a workout in a race" do
      activity[:race] = true
      expect(build["workout"]).to be(false)
    end
  end

  # ⚠️ The coordinates of a Zwift world are in an ocean.
  it "has no route for a Zwift world that has no map" do
    latitudes.replace([ 0.0, 0.01, 0.02 ])
    longitudes.replace([ 0.0, 0.01, 0.02 ])

    expect(build).to include("route" => [], "world" => nil)
  end

  it "refuses an activity of a different sport" do
    activity[:type] = "WeightTraining"
    expect { build }.to raise_error(described_class::Unsupported)
  end

  it "does not support an activity that Intervals.icu got from Strava only" do
    expect(described_class.supported?(activity)).to be(true)
    expect(described_class.supported?({ id: "1", type: "Ride", _note: "STRAVA activities are not available via the API" })).to be(false)
  end
end
