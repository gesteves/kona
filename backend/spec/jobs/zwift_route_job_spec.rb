require "rails_helper"

RSpec.describe ZwiftRouteJob do
  let(:activity) { { id: "i1", source: "ZWIFT", strava_id: "123" } }
  let(:description) { "🗺️ Tempus Fugit in Watopia\n🔥 9.7 Whoop Strain" }
  let(:intervals) { instance_double(Intervals, activity!: activity, update_activity!: nil) }
  let(:strava) { instance_double(Strava, connected?: true, activity: { name: "Ride", description: description }) }

  before do
    allow(Intervals).to receive(:new).and_return(intervals)
    allow(Strava).to receive(:new).and_return(strava)
  end

  it "writes the route and the world of the Strava description to Intervals.icu" do
    described_class.new.perform("i1")

    expect(strava).to have_received(:activity).with("123")
    expect(intervals).to have_received(:update_activity!).with("i1", { Location: "Tempus Fugit in Watopia" })
  end

  it "does not replace a Location that is there, and does not read Strava" do
    activity[:Location] = "Home"

    described_class.new.perform("i1")

    expect(strava).not_to have_received(:activity)
    expect(intervals).not_to have_received(:update_activity!)
  end

  it "writes nothing when the description has no map line" do
    allow(strava).to receive(:activity).and_return({ name: "Ride", description: nil })

    described_class.new.perform("i1")

    expect(intervals).not_to have_received(:update_activity!)
  end

  it "does not read Strava for an activity that is not from Zwift, or that has no Strava id" do
    [ { source: "GARMIN_CONNECT" }, { strava_id: nil } ].each do |change|
      allow(intervals).to receive(:activity!).and_return(activity.merge(change))
      described_class.new.perform("i1")
    end

    expect(strava).not_to have_received(:activity)
    expect(intervals).not_to have_received(:update_activity!)
  end

  it "does nothing when Strava is not connected" do
    allow(strava).to receive(:connected?).and_return(false)

    described_class.new.perform("i1")

    expect(strava).not_to have_received(:activity)
    expect(intervals).not_to have_received(:update_activity!)
  end

  it "fails permanently when Intervals.icu does not have the custom field" do
    allow(intervals).to receive(:update_activity!).and_raise(ApplicationService::HttpError.new(422, "", "url"))

    expect { described_class.new.perform("i1") }.to raise_error(PermanentError, /i1/)
  end

  it "lets each other HTTP failure raise as it is, thus Sidekiq retries" do
    allow(strava).to receive(:activity).and_raise(ApplicationService::HttpError.new(429, "", "url"))

    expect { described_class.new.perform("i1") }.to raise_error(ApplicationService::HttpError)
  end
end
