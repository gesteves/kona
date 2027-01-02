require "rails_helper"

RSpec.describe WhoopWebhookProcessor do
  subject(:processor) { described_class.new(whoop: whoop, intervals: intervals, location: location) }

  let(:whoop) { instance_double(Whoop) }
  let(:intervals) { instance_double(Intervals) }
  let(:location) { instance_double(Location, time_zone: "America/Denver") }

  def whoop_workout(start_time:, type: "Cycling", strain: 12.4)
    { id: "w1", activity_type: type, start_time: Time.iso8601(start_time), strain: strain }
  end

  describe "workout.updated" do
    let(:workout_start) { "2026-07-09T13:30:00Z" } # 07:30 local in Denver
    let(:activity) { { id: "i1", type: "Ride", start_date: "2026-07-09T13:31:00Z" } }

    before do
      allow(whoop).to receive(:get_workout).with("w1").and_return(whoop_workout(start_time: workout_start))
      allow(intervals).to receive(:activities!).and_return([ activity ])
    end

    it "finds the matching activity and enqueues its description" do
      processor.process("workout.updated", "w1")

      expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 7, 8), newest: Date.new(2026, 7, 10))
      expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i1")
    end

    it "searches around the workout's date in the athlete's timezone, not the UTC date" do
      # 23:30 local time on the 8th is 05:30 UTC on the 9th. The local date must apply.
      allow(whoop).to receive(:get_workout).and_return(whoop_workout(start_time: "2026-07-09T05:30:00Z"))
      allow(intervals).to receive(:activities!).and_return([])

      processor.process("workout.updated", "w1")

      expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 7, 7), newest: Date.new(2026, 7, 9))
    end

    it "does nothing when the workout isn't found or scored" do
      allow(whoop).to receive(:get_workout).and_return(nil)

      processor.process("workout.updated", "w1")

      expect(intervals).not_to have_received(:activities!)
      expect(ActivityDescriptionJob.jobs).to be_empty
    end

    it "does nothing when no activity matches" do
      allow(intervals).to receive(:activities!).and_return([ { id: "i2", type: "Run", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(ActivityDescriptionJob.jobs).to be_empty
    end

    it "enqueues the description for a ski match" do
      allow(whoop).to receive(:get_workout).and_return(whoop_workout(start_time: workout_start, type: "Skiing"))
      allow(intervals).to receive(:activities!).and_return([ { id: "i4", type: "NordicSki", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i4")
    end

    it "skips the description for a match that is not a swim, ride, run, or ski" do
      allow(whoop).to receive(:get_workout).and_return(whoop_workout(start_time: workout_start, type: "Strength"))
      allow(intervals).to receive(:activities!).and_return([ { id: "i3", type: "WeightTraining", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(ActivityDescriptionJob.jobs).to be_empty
    end
  end

  %w[workout.deleted sleep.updated sleep.deleted recovery.updated recovery.deleted].each do |event_type|
    it "does nothing for #{event_type}" do
      processor.process(event_type, "x")

      expect(ActivityDescriptionJob.jobs).to be_empty
    end
  end
end
