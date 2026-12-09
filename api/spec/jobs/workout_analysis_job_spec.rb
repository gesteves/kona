require "rails_helper"

RSpec.describe WorkoutAnalysisJob do
  include ActiveSupport::Testing::TimeHelpers

  let(:routine) { instance_double(WorkoutAnalysisRoutine, configured?: true) }
  let(:now) { Time.utc(2026, 7, 9, 18) }

  before { allow(WorkoutAnalysisRoutine).to receive(:new).and_return(routine) }

  around { |example| travel_to(now) { example.run } }

  describe ".enqueue" do
    let(:activity) { { id: "i1", type: "Ride", start_date: "2026-07-09T14:00:00Z" } }

    it "adds a recent ride at once" do
      described_class.enqueue(activity)
      expect(described_class).to have_enqueued_sidekiq_job("i1")
    end

    it "adds the job after the delay" do
      described_class.enqueue(activity, delay: described_class::DELAY)
      expect(described_class).to have_enqueued_sidekiq_job("i1").in(described_class::DELAY)
    end

    it "adds a run and a swim" do
      described_class.enqueue(activity.merge(id: "i2", type: "Run"))
      described_class.enqueue(activity.merge(id: "i3", type: "OpenWaterSwim"))

      expect(described_class).to have_enqueued_sidekiq_job("i2")
      expect(described_class).to have_enqueued_sidekiq_job("i3")
    end

    it "skips each other sport" do
      described_class.enqueue(activity.merge(type: "WeightTraining"))
      described_class.enqueue(activity.merge(type: "NordicSki"))
      expect(described_class.jobs).to be_empty
    end

    # A Whoop edit to an old workout must not start an analysis.
    it "skips an activity older than RECENT" do
      described_class.enqueue(activity.merge(start_date: (now - described_class::RECENT - 1.minute).iso8601))
      expect(described_class.jobs).to be_empty
    end

    it "skips an activity with no start date" do
      described_class.enqueue(activity.merge(start_date: nil))
      expect(described_class.jobs).to be_empty
    end

    it "skips everything when the routine is not configured" do
      allow(routine).to receive(:configured?).and_return(false)
      described_class.enqueue(activity)
      expect(described_class.jobs).to be_empty
    end
  end

  describe "#perform" do
    before { allow(routine).to receive(:fire!) }

    it "fires the routine for the activity" do
      described_class.new.perform("i1")
      expect(routine).to have_received(:fire!).with("i1")
    end

    # The Strava path and the Whoop path both add a job. The first one fires, and the second one
    # does nothing.
    it "fires one time only for each activity" do
      described_class.new.perform("i1")
      described_class.new.perform("i1")
      expect(routine).to have_received(:fire!).once
    end

    it "releases the key on a failure, thus a retry can fire" do
      error = ApplicationService::HttpError.new(529, "", "https://api.anthropic.test")
      allow(routine).to receive(:fire!).and_raise(error)

      expect { described_class.new.perform("i1") }.to raise_error(error)

      allow(routine).to receive(:fire!)
      described_class.new.perform("i1")
      expect(routine).to have_received(:fire!).twice
    end

    it "fails permanently when the token or the routine is not valid" do
      allow(routine).to receive(:fire!).and_raise(ApplicationService::HttpError.new(401, "", "https://api.anthropic.test"))
      expect { described_class.new.perform("i1") }.to raise_error(PermanentError, /HTTP 401/)
    end
  end
end
