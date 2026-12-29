require "rails_helper"

RSpec.describe IntervalsNameJob do
  let(:source) { { name: "Morning Run", description: "New text", start_date_local: "2026-07-09T06:30:00Z" } }
  let(:activity) { { id: "i2", strava_id: "123", name: "Teton County Running", description: "Old text" } }
  let(:strava) { instance_double(Strava, connected?: true, activity: source) }
  let(:intervals) { instance_double(Intervals, activities!: [ { id: "i1", strava_id: "555" }, activity ], update_activity!: nil) }

  before do
    allow(Strava).to receive(:new).and_return(strava)
    allow(Intervals).to receive(:new).and_return(intervals)
  end

  it "copies the name only, and looks near the date of the activity" do
    described_class.new.perform("123")

    expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 7, 8), newest: Date.new(2026, 7, 10))
    expect(intervals).to have_received(:update_activity!).with("i2", { name: "Morning Run" })
  end

  it "writes nothing when the name is the same, whatever the description" do
    activity[:name] = "Morning Run"

    described_class.new.perform("123")

    expect(intervals).not_to have_received(:update_activity!)
  end

  it "writes nothing for a blank name" do
    source[:name] = ""

    described_class.new.perform("123")

    expect(intervals).not_to have_received(:update_activity!)
  end

  it "raises ActivityNotSynced while Intervals.icu does not have the activity" do
    allow(intervals).to receive(:activities!).and_return([])

    expect { described_class.new.perform("123") }.to raise_error(StravaActivityJob::ActivityNotSynced)
  end

  it "does nothing when Strava is not connected" do
    allow(strava).to receive(:connected?).and_return(false)

    described_class.new.perform("123")

    expect(strava).not_to have_received(:activity)
    expect(intervals).not_to have_received(:update_activity!)
  end

  it "fails permanently for an activity that is gone" do
    allow(strava).to receive(:activity).and_raise(ApplicationService::HttpError.new(404, "", "url"))

    expect { described_class.new.perform("123") }.to raise_error(PermanentError, /123/)
  end

  it "lets each other HTTP failure raise as it is, thus Sidekiq retries" do
    allow(strava).to receive(:activity).and_raise(ApplicationService::HttpError.new(429, "", "url"))

    expect { described_class.new.perform("123") }.to raise_error(ApplicationService::HttpError)
  end
end
