require "rails_helper"

RSpec.describe WhoopWebhookProcessor do
  subject(:processor) { described_class.new(whoop: whoop, intervals: intervals, location: location) }

  let(:whoop) { instance_double(Whoop) }
  let(:intervals) { instance_double(Intervals) }
  let(:location) { instance_double(Location, time_zone: timezone) }
  let(:timezone) { "America/Denver" }

  before do
    allow(intervals).to receive(:update_wellness!)
    allow(intervals).to receive(:update_activity!)
  end

  # A cycle with a SCORE, whose end is on the given local date in the timezone of the athlete.
  def cycle_for(date, strain: 14.2, score_state: "SCORED")
    end_time = Time.find_zone!(timezone).parse("#{date} 06:00:00").utc.iso8601
    { id: 1, score_state: score_state, end: end_time, score: { strain: strain } }
  end

  def whoop_workout(start_time:, type: "Cycling", strain: 12.4)
    { id: "w1", activity_type: type, start_time: Time.iso8601(start_time), strain: strain }
  end

  describe "workout.updated" do
    let(:workout_start) { "2026-07-09T13:30:00Z" } # 07:30 local in Denver
    let(:activity) { { id: "i1", type: "Ride", start_date: "2026-07-09T13:31:00Z" } }

    before do
      allow(whoop).to receive(:get_workout).with("w1").and_return(whoop_workout(start_time: workout_start))
      allow(whoop).to receive(:raw_cycles).and_return([ cycle_for(Date.new(2026, 7, 9)) ])
      allow(intervals).to receive(:activities!).and_return([ activity ])
    end

    it "refreshes the workout's local date, writes WhoopWorkoutStrain, and enqueues the description" do
      processor.process("workout.updated", "w1")

      expect(whoop).to have_received(:raw_cycles).with("2026-07-08", "2026-07-10")
      expect(intervals).to have_received(:update_wellness!).with("2026-07-09", WhoopStrain: 14.2)
      expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 7, 8), newest: Date.new(2026, 7, 10))
      expect(intervals).to have_received(:update_activity!).with("i1", WhoopWorkoutStrain: 12.4)
      expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i1")
    end

    # The Whoop score starts the analysis at once, after the strain write.
    it "hands the matched activity to WorkoutAnalysisJob" do
      allow(WorkoutAnalysisJob).to receive(:enqueue)

      processor.process("workout.updated", "w1")

      expect(intervals).to have_received(:update_activity!).ordered
      expect(WorkoutAnalysisJob).to have_received(:enqueue).with(activity).ordered
    end

    it "uses the workout's date in the athlete's timezone, not the UTC date" do
      # 23:30 local time on the 8th is 05:30 UTC on the 9th. The local date must apply.
      late_workout = whoop_workout(start_time: "2026-07-09T05:30:00Z")
      allow(whoop).to receive(:get_workout).and_return(late_workout)
      allow(intervals).to receive(:activities!).and_return([])
      allow(whoop).to receive(:raw_cycles).and_return([ cycle_for(Date.new(2026, 7, 8)) ])

      processor.process("workout.updated", "w1")

      expect(whoop).to have_received(:raw_cycles).with("2026-07-07", "2026-07-09")
      expect(intervals).to have_received(:update_wellness!).with("2026-07-08", WhoopStrain: 14.2)
    end

    it "skips silently when the workout isn't found or scored" do
      allow(whoop).to receive(:get_workout).and_return(nil)

      processor.process("workout.updated", "w1")

      expect(intervals).not_to have_received(:update_wellness!)
      expect(intervals).not_to have_received(:update_activity!)
    end

    it "refreshes wellness but skips the activity write when nothing matches" do
      allow(intervals).to receive(:activities!).and_return([ { id: "i2", type: "Run", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(intervals).to have_received(:update_wellness!)
      expect(intervals).not_to have_received(:update_activity!)
      expect(ActivityDescriptionJob.jobs).to be_empty
      expect(WorkoutAnalysisJob.jobs).to be_empty
    end

    it "enqueues the description for a ski match" do
      allow(whoop).to receive(:get_workout).and_return(whoop_workout(start_time: workout_start, type: "Skiing"))
      allow(intervals).to receive(:activities!).and_return([ { id: "i4", type: "NordicSki", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i4")
    end

    it "writes strain but skips the description for non-swim/bike/run/ski matches" do
      strength_workout = whoop_workout(start_time: workout_start, type: "Strength")
      allow(whoop).to receive(:get_workout).and_return(strength_workout)
      allow(intervals).to receive(:activities!).and_return([ { id: "i3", type: "WeightTraining", start_date: "2026-07-09T13:31:00Z" } ])

      processor.process("workout.updated", "w1")

      expect(intervals).to have_received(:update_activity!).with("i3", WhoopWorkoutStrain: 12.4)
      expect(ActivityDescriptionJob.jobs).to be_empty
    end

    it "still enqueues the description when the strain write 422s (missing custom field)" do
      allow(intervals).to receive(:update_activity!).and_raise(ApplicationService::HttpError.new(422, "no field", "url"))
      allow(Rails.logger).to receive(:warn)

      processor.process("workout.updated", "w1")

      expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i1")
    end
  end

  describe "sleep.updated" do
    let(:sleep_data) do
      {
        id: "s1",
        cycle_id: 42,
        nap: false,
        end: "2026-01-02T04:30:00Z",
        timezone_offset: "-05:00",
        score_state: "SCORED",
        score: { sleep_performance_percentage: 88 }
      }
    end

    before do
      allow(whoop).to receive(:get_sleep).with("s1").and_return(sleep_data)
      allow(whoop).to receive(:raw_cycles).and_return([])
    end

    it "refreshes today and yesterday, and writes WhoopSleepPerformance for the offset end date" do
      today = Time.find_zone!(timezone).today

      processor.process("sleep.updated", "s1")

      # One fetch covers both days, with one extra day at each end. It is not one fetch for each
      # day: two separate requests read the same data two times and cover a span of 4 days.
      expect(whoop).to have_received(:raw_cycles).with((today - 2).iso8601, (today + 1).iso8601).once
      # 04:30Z at -05:00 is 23:30 on the previous day.
      expect(intervals).to have_received(:update_wellness!).with("2026-01-01", WhoopSleepPerformance: 88)
    end

    it "handles Z and colon-less positive offsets" do
      allow(whoop).to receive(:get_sleep).and_return(sleep_data.merge(timezone_offset: "Z"))
      processor.process("sleep.updated", "s1")
      expect(intervals).to have_received(:update_wellness!).with("2026-01-02", WhoopSleepPerformance: 88)

      allow(whoop).to receive(:get_sleep).and_return(sleep_data.merge(end: "2026-01-01T22:30:00Z", timezone_offset: "+0200"))
      processor.process("sleep.updated", "s1")
      # 22:30Z at +02:00 is 00:30 on the next day.
      expect(intervals).to have_received(:update_wellness!).with("2026-01-02", WhoopSleepPerformance: 88).twice
    end

    # A retry cannot make this payload parse, thus the code reports it and writes nothing.
    it "reports an offset that it cannot read and skips the write, and does not raise" do
      allow(whoop).to receive(:get_sleep).and_return(sleep_data.merge(timezone_offset: "PST"))
      allow(ErrorReporter).to receive(:report_upstream)

      expect { processor.process("sleep.updated", "s1") }.not_to raise_error
      expect(intervals).not_to have_received(:update_wellness!)
      expect(ErrorReporter).to have_received(:report_upstream).with(a_string_including("PST"), hash_including(service: "WhoopWebhookProcessor"))
    end

    it "skips naps" do
      allow(whoop).to receive(:get_sleep).and_return(sleep_data.merge(nap: true))

      processor.process("sleep.updated", "s1")

      expect(intervals).not_to have_received(:update_wellness!).with(anything, hash_including(:WhoopSleepPerformance))
    end

    it "skips sleeps without a performance percentage" do
      allow(whoop).to receive(:get_sleep).and_return(sleep_data.merge(score: {}))

      processor.process("sleep.updated", "s1")

      expect(intervals).not_to have_received(:update_wellness!).with(anything, hash_including(:WhoopSleepPerformance))
    end

    it "skips missing/unscored sleeps" do
      allow(whoop).to receive(:get_sleep).and_return(nil)

      expect { processor.process("sleep.updated", "s1") }.not_to raise_error
    end
  end

  describe "recovery.updated" do
    let(:sleep_data) do
      { id: "s1", cycle_id: 42, end: "2026-01-02T04:30:00Z", timezone_offset: "-05:00", score_state: "SCORED" }
    end
    let(:recovery) { { cycle_id: 42, score_state: "SCORED", score: { recovery_score: 82 } } }

    before do
      allow(whoop).to receive(:raw_cycles).and_return([])
      allow(whoop).to receive(:get_sleep).with("s1").and_return(sleep_data)
      allow(whoop).to receive(:get_recovery_for_cycle).with(42).and_return(recovery)
    end

    it "writes WhoopRecovery for the sleep's offset end date" do
      processor.process("recovery.updated", "s1")

      expect(intervals).to have_received(:update_wellness!).with("2026-01-01", WhoopRecovery: 82)
    end

    it "skips when the recovery isn't scored" do
      allow(whoop).to receive(:get_recovery_for_cycle).and_return(nil)

      processor.process("recovery.updated", "s1")

      expect(intervals).not_to have_received(:update_wellness!).with(anything, hash_including(:WhoopRecovery))
    end

    it "skips when the sleep isn't found" do
      allow(whoop).to receive(:get_sleep).and_return(nil)

      processor.process("recovery.updated", "s1")

      expect(whoop).not_to have_received(:get_recovery_for_cycle)
    end
  end

  describe "other event types" do
    before { allow(whoop).to receive(:raw_cycles).and_return([ cycle_for(Time.find_zone!(timezone).today) ]) }

    %w[workout.deleted sleep.deleted recovery.deleted].each do |event_type|
      it "refreshes only today's strain for #{event_type}" do
        today = Time.find_zone!(timezone).today

        processor.process(event_type, "x1")

        expect(whoop).to have_received(:raw_cycles).once
        expect(intervals).to have_received(:update_wellness!).with(today.iso8601, WhoopStrain: 14.2)
      end
    end
  end

  describe "daily strain refresh" do
    before { allow(whoop).to receive(:raw_cycles).and_return(cycles) }

    context "with an in-progress cycle (no end)" do
      let(:cycles) { [ { id: 1, score_state: "SCORED", end: nil, score: { strain: 9.9 } } ] }

      it "counts it as today" do
        today = Time.find_zone!(timezone).today

        processor.process("recovery.deleted", "x1")

        expect(intervals).to have_received(:update_wellness!).with(today.iso8601, WhoopStrain: 9.9)
      end
    end

    context "with only unscored cycles" do
      let(:cycles) { [ cycle_for(Time.find_zone!(timezone).today, score_state: "PENDING_SCORE") ] }

      it "leaves wellness untouched" do
        processor.process("recovery.deleted", "x1")

        expect(intervals).not_to have_received(:update_wellness!)
      end
    end

    context "with no cycle for the date" do
      let(:cycles) { [] }

      it "leaves wellness untouched" do
        processor.process("recovery.deleted", "x1")

        expect(intervals).not_to have_received(:update_wellness!)
      end
    end
  end

  describe "the missing-custom-field guard" do
    before { allow(whoop).to receive(:raw_cycles).and_return([ cycle_for(Time.find_zone!(timezone).today) ]) }

    it "warns and continues on a 422" do
      allow(intervals).to receive(:update_wellness!).and_raise(ApplicationService::HttpError.new(422, "no such field", "url"))
      allow(Rails.logger).to receive(:warn)

      expect { processor.process("recovery.deleted", "x1") }.not_to raise_error
      expect(Rails.logger).to have_received(:warn).with(/Create the custom field/)
    end

    it "propagates other HTTP errors so the job can retry" do
      allow(intervals).to receive(:update_wellness!).and_raise(ApplicationService::HttpError.new(500, "boom", "url"))

      expect { processor.process("recovery.deleted", "x1") }.to raise_error(ApplicationService::HttpError)
    end
  end

  describe "offset parsing" do
    it "gives nil for an unrecognized offset, and reports it" do
      allow(ErrorReporter).to receive(:report_upstream)
      expect(processor.send(:local_date_from_offset, "2026-01-01T12:00:00Z", "PST")).to be_nil
      expect(ErrorReporter).to have_received(:report_upstream)
    end
  end
end
