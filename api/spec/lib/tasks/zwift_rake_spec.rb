require "rails_helper"
require "rake"

RSpec.describe "zwift:backfill" do
  include ActiveSupport::Testing::TimeHelpers

  before(:all) do
    Rails.application.load_tasks unless Rake::Task.task_defined?("zwift:backfill")
  end

  it "adds a job for each Zwift activity of the past 30 days that is on Strava" do
    intervals = instance_double(Intervals, activities!: [
      { id: "i1", source: "ZWIFT", strava_id: "1" },
      { id: "i2", source: "GARMIN_CONNECT", strava_id: "2" },
      { id: "i3", source: "ZWIFT", strava_id: nil }
    ])
    allow(Intervals).to receive(:new).and_return(intervals)
    allow_any_instance_of(Location).to receive(:time_zone).and_return("America/Denver")

    Rake::Task["zwift:backfill"].reenable
    travel_to(Time.utc(2026, 12, 29, 20)) do
      expect { Rake::Task["zwift:backfill"].invoke }.to output(/Added 1 /).to_stdout
    end

    expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 11, 29), newest: Date.new(2026, 12, 29))
    expect(ZwiftRouteJob.jobs.map { |job| job["args"] }).to eq([ [ "i1" ] ])
  end
end
