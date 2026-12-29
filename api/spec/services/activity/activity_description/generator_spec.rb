require "rails_helper"

RSpec.describe ActivityDescription::Generator do
  subject(:generator) do
    described_class.new(intervals: intervals, strava: strava, whoop: whoop, location: location, trainer_road: trainer_road)
  end

  let(:intervals) do
    instance_double(
      Intervals,
      temperature_unit: :celsius,
      activity_streams: nil,
      wellness: nil,
      race_events: []
    )
  end
  let(:strava) do
    instance_double(Strava, connected?: true, activity: { name: "Morning Ride", description: nil }, update_activity!: nil)
  end
  let(:whoop) { instance_double(Whoop, configured?: true, connected?: true, workouts_between: []) }
  let(:location) { instance_double(Location, time_zone: "America/Denver") }
  let(:trainer_road) { instance_double(TrainerRoad, connected?: true, planned_workouts: [], race_name: nil) }

  # A scored Whoop workout that matches the activity below.
  def whoop_workout(strain)
    { id: "w1", activity_type: "Cycling", start_time: Time.iso8601("2026-07-09T13:30:00Z"), strain: strain }
  end

  let(:activity) do
    {
      id: "i1",
      strava_id: "s1",
      type: "Ride",
      name: "Morning Ride",
      description: nil,
      start_date: "2026-07-09T13:30:00Z",
      start_date_local: "2026-07-09T07:30:00",
      moving_time: 3600,
      icu_average_watts: 200,
      trainer: true
    }
  end

  before do
    allow(intervals).to receive(:activity!).with("i1").and_return(activity)
    allow($redis).to receive(:set).and_return(true)
    allow($redis).to receive(:del)
    stub_env("ANTHROPIC_API_KEY" => nil)
  end

  describe "the dedup lock" do
    it "takes and releases a per-activity Redis lock" do
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return("1")

      generator.generate!("i1")

      expect($redis).to have_received(:set).with("activity:description_lock:i1", "1", nx: true, ex: 600)
      expect($redis).to have_received(:del).with("activity:description_lock:i1")
    end

    # ⚠️ The second of two close webhooks can be the run with the Whoop strain, thus the job runs it
    # again later and does not drop it.
    it "gives :busy (and doesn't release the other run's lock) when the lock is held" do
      allow($redis).to receive(:set).and_return(false)
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return("another-job")

      expect(generator.generate!("i1", lock_token: "job-1")).to eq(:busy)

      expect(intervals).not_to have_received(:activity!)
      expect($redis).not_to have_received(:del)
    end

    # ⚠️ A process that dies leaves the lock, and the retry comes some seconds later. Without this
    # the retry would read its own lock as another run.
    it "enters the lock that its own earlier attempt left" do
      allow($redis).to receive(:set).and_return(false)
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return("job-1")

      generator.generate!("i1", lock_token: "job-1")

      expect(intervals).to have_received(:activity!)
      expect($redis).to have_received(:del).with("activity:description_lock:i1")
    end

    it "releases the lock even when the run raises" do
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return("1")
      allow(intervals).to receive(:activity!).and_raise("boom")

      expect { generator.generate!("i1") }.to raise_error("boom")
      expect($redis).to have_received(:del).with("activity:description_lock:i1")
    end

    # ⚠️ A run that is longer than LOCK_TTL has no lock at its end. The key then belongs to the run
    # that took it after the expiry, and a delete would let a third run in.
    it "leaves a lock that a different run took after its own lock expired" do
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return("job-2")

      generator.generate!("i1", lock_token: "job-1")

      expect(intervals).to have_received(:activity!)
      expect($redis).not_to have_received(:del)
    end

    it "does not delete a lock that expired and that no run took" do
      allow($redis).to receive(:get).with("activity:description_lock:i1").and_return(nil)

      generator.generate!("i1", lock_token: "job-1")

      expect($redis).not_to have_received(:del)
    end
  end

  describe "eligibility" do
    it "skips non-swim/bike/run/ski activities without writing" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(type: "WeightTraining"))

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end

    it "skips pool swims without writing" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(type: "Swim", pool_length: 25.0))

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end
  end

  describe "composition and write" do
    # The owner writes in Strava, thus the words above the stat block come from the Strava copy.
    it "writes the composed description, preserving user prose above the stat block" do
      allow(strava).to receive(:activity).with("s1").and_return({ name: "Morning Ride", description: "Felt great.\n\n⚡️ Avg 190 W" })
      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(12.42) ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with(
        "s1",
        description: "Felt great.\n\n⚡️ Avg 200 W\n🔥 12.4 Whoop Strain"
      )
    end

    # Strava documents no webhook event for a change of the description alone.
    it "adds the copy to Intervals.icu after the write" do
      generator.generate!("i1")

      expect(IntervalsActivityJob).to have_enqueued_sidekiq_job("s1").in(30.seconds)
    end

    # ⚠️ The second run of an activity often makes the same text. Strava must not get it again.
    it "does not write a description that Strava already has, whatever its line ends" do
      allow(strava).to receive(:activity).and_return({ name: "Morning Ride", description: "⚡️ Avg 200 W\r\n" })

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
      expect(IntervalsActivityJob.jobs).to be_empty
    end

    it "skips the write when there's nothing to change" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(icu_average_watts: nil))
      allow(strava).to receive(:activity).and_return({ name: nil, description: nil })

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end

    it "tidies a Rouvy name alongside the description" do
      allow(strava).to receive(:activity).and_return({ name: "ROUVY - Klahane Ridge - 2026-08-12", description: nil })

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with(
        "s1",
        name: "Rouvy - Klahane Ridge",
        description: "⚡️ Avg 200 W"
      )
    end

    it "writes the name alone when the composed description is empty" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(icu_average_watts: nil))
      allow(strava).to receive(:activity).and_return({ name: "ROUVY - Klahane Ridge - 2026-08-12", description: nil })

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", name: "Rouvy - Klahane Ridge")
    end
  end

  describe "the Strava write" do
    it "writes the description to Strava" do
      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    # The Strava webhook starts a new run when the copy arrives.
    it "skips, before any read of Strava, an activity with no Strava id yet" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(strava_id: nil))

      generator.generate!("i1")

      expect(strava).not_to have_received(:activity)
      expect(strava).not_to have_received(:update_activity!)
    end

    it "skips when Strava is not connected" do
      allow(strava).to receive(:connected?).and_return(false)

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end
  end

  describe "the race-day names" do
    let(:race) { "Ironman 70.3 Washington Tri-Cities" }
    let(:legs) do
      [
        { id: "i0", type: "OpenWaterSwim", start_date: "2026-07-09T13:00:00Z", external_id: "f1" },
        { id: "i2", type: "Transition", start_date: "2026-07-09T13:30:00Z", external_id: "f1" },
        activity.merge(external_id: "f1", trainer: false),
        { id: "i4", type: "Transition", start_date: "2026-07-09T16:00:00Z", external_id: "f1" },
        { id: "i5", type: "Run", start_date: "2026-07-09T16:05:00Z", external_id: "f1" }
      ]
    end

    before do
      allow(trainer_road).to receive(:race_name).with(Date.new(2026, 7, 9)).and_return(race)
      allow(intervals).to receive(:activities!).with(oldest: Date.new(2026, 7, 9), newest: Date.new(2026, 7, 9)).and_return(legs)
    end

    it "gives a leg the race name, with its description" do
      allow(intervals).to receive(:activity!).and_return(legs[2])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", name: "#{race} – Bike", description: "⚡️ Avg 200 W")
    end

    # A transition gets no description, and it still gets its name.
    it "gives a transition its name alone" do
      allow(intervals).to receive(:activity!).and_return(legs[1].merge(strava_id: "s2", start_date_local: "2026-07-09T07:30:00"))

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s2", name: "#{race} – T1")
    end

    it "changes nothing on a day with no race" do
      allow(trainer_road).to receive(:race_name).and_return(nil)
      allow(intervals).to receive(:activity!).and_return(legs[2])

      generator.generate!("i1")

      expect(intervals).not_to have_received(:activities!)
      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    it "keeps the usual name when TrainerRoad fails" do
      allow(trainer_road).to receive(:race_name).and_raise("feed down")
      allow(intervals).to receive(:activity!).and_return(legs[2])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    # The swim was cancelled, and the bike and the run are separate files that arrive at different
    # times. The run queues the bike again, one time, thus the bike gets its name too.
    context "with the legs in separate files" do
      let(:legs) do
        [
          activity.merge(external_id: "bike-file", trainer: false),
          { id: "i9", type: "Run", start_date: "2026-07-09T16:05:00Z", external_id: "watch-file" }
        ]
      end

      before { allow(intervals).to receive(:activity!).and_return(legs.first) }

      it "names the bike and queues the run one time" do
        generator.generate!("i1")

        expect(strava).to have_received(:update_activity!).with("s1", name: "#{race} – Bike", description: "⚡️ Avg 200 W")
        expect($redis).to have_received(:set).with("activity:race_pair:i1:i9", "1", nx: true, ex: 1.day.to_i)
        expect(ActivityDescriptionJob).to have_enqueued_sidekiq_job("i9")
      end

      it "does not queue the other leg a second time" do
        allow($redis).to receive(:set).with("activity:race_pair:i1:i9", "1", nx: true, ex: 1.day.to_i).and_return(false)

        generator.generate!("i1")

        expect(ActivityDescriptionJob.jobs).to be_empty
      end
    end

    it "gives a running race the name of the Intervals.icu race, when TrainerRoad has none" do
      run = activity.merge(type: "Run", distance: 21_300.0, icu_average_watts: nil)
      allow(trainer_road).to receive(:race_name).and_return(nil)
      allow(intervals).to receive(:activity!).and_return(run)
      allow(intervals).to receive(:race_events).with(Date.new(2026, 7, 9))
        .and_return([ { name: "Grand Teton Half Marathon", type: "Run", distance: 21_097.0 } ])
      allow(intervals).to receive(:activities!).and_return([ run ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", name: "Grand Teton Half Marathon")
    end

    # ⚠️ The name of a running race comes from Intervals.icu, and it needs the calendar too.
    it "gives a running race no name and no track when no calendar is connected" do
      run = activity.merge(type: "Run", distance: 21_300.0, trainer: false, stream_types: %w[latlng time])
      allow(MapboxTileset).to receive(:configured?).and_return(true)
      allow(trainer_road).to receive_messages(connected?: false, race_name: nil)
      allow(intervals).to receive(:activity!).and_return(run)
      allow(intervals).to receive(:race_events)
        .and_return([ { name: "Grand Teton Half Marathon", type: "Run", distance: 21_097.0 } ])
      allow(intervals).to receive(:activities!).and_return([ run ])

      generator.generate!("i1")

      expect(intervals).not_to have_received(:race_events)
      expect(strava).not_to have_received(:update_activity!).with("s1", hash_including(:name))
      expect(RaceTrackJob.jobs).to be_empty
    end

    it "still skips a transition on a day with no race" do
      allow(trainer_road).to receive(:race_name).and_return(nil)
      allow(intervals).to receive(:activity!).and_return(legs[1].merge(strava_id: "s2", start_date_local: "2026-07-09T07:30:00"))

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end

    describe "the Course maps track" do
      let(:track_key) { "activity:race_track:i1" }
      let(:bike) { legs[2].merge(stream_types: %w[latlng time]) }

      before { allow(MapboxTileset).to receive(:configured?).and_return(true) }

      it "queues the track of a leg one time" do
        allow(intervals).to receive(:activity!).and_return(bike)

        generator.generate!("i1")

        expect($redis).to have_received(:set).with(track_key, "1", nx: true, ex: 30.days.to_i)
        expect(RaceTrackJob).to have_enqueued_sidekiq_job("i1", "#{race} – Bike", "Cycling")
      end

      # ⚠️ The owner can delete the track, and a later run must not add it again.
      it "does not queue the track a second time" do
        allow(intervals).to receive(:activity!).and_return(bike)
        allow($redis).to receive(:set).with(track_key, "1", nx: true, ex: 30.days.to_i).and_return(false)

        generator.generate!("i1")

        expect(RaceTrackJob.jobs).to be_empty
      end

      it "queues the track of a running race" do
        run = activity.merge(type: "Run", distance: 21_300.0, trainer: false, stream_types: %w[latlng time])
        allow(trainer_road).to receive(:race_name).and_return(nil)
        allow(intervals).to receive(:activity!).and_return(run)
        allow(intervals).to receive(:race_events).and_return([ { name: "Grand Teton Half Marathon", type: "Run", distance: 21_097.0 } ])
        allow(intervals).to receive(:activities!).and_return([ run ])

        generator.generate!("i1")

        expect(RaceTrackJob).to have_enqueued_sidekiq_job("i1", "Grand Teton Half Marathon", "Running")
      end

      {
        "a transition" => ->(leg) { leg.merge(type: "Transition", id: "i2") },
        "an indoor leg" => ->(leg) { leg.merge(trainer: true) },
        "a leg with no GPS stream" => ->(leg) { leg.merge(stream_types: %w[time]) }
      }.each do |label, change|
        it "queues no track for #{label}" do
          allow(intervals).to receive(:activity!).and_return(change.call(bike))

          generator.generate!("i1")

          expect(RaceTrackJob.jobs).to be_empty
        end
      end

      it "queues no track on a day with no race" do
        allow(trainer_road).to receive(:race_name).and_return(nil)
        allow(intervals).to receive(:activity!).and_return(bike)

        generator.generate!("i1")

        expect(RaceTrackJob.jobs).to be_empty
      end

      it "queues no track when Mapbox has no configuration" do
        allow(MapboxTileset).to receive(:configured?).and_return(false)
        allow(intervals).to receive(:activity!).and_return(bike)

        generator.generate!("i1")

        expect(RaceTrackJob.jobs).to be_empty
      end
    end
  end

  describe "the Whoop strain" do
    it "gets the strain of the matching workout from Whoop, in a window around the activity" do
      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(14.2) ])

      generator.generate!("i1")

      expect(whoop).to have_received(:workouts_between).with(Time.utc(2026, 7, 9, 12, 30), Time.utc(2026, 7, 9, 15, 30))
      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W\n🔥 14.2 Whoop Strain")
    end

    it "gives no 🔥 line when no workout matches" do
      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(14.2).merge(activity_type: "Running") ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    it "loses only the 🔥 line when Whoop fails" do
      allow(whoop).to receive(:workouts_between).and_raise("Whoop down")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    it "asks Whoop nothing for a swim, or without a Whoop connection" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(type: "OpenWaterSwim"))
      generator.generate!("i1")

      allow(intervals).to receive(:activity!).and_return(activity)
      allow(whoop).to receive(:connected?).and_return(false)
      generator.generate!("i1")

      expect(whoop).not_to have_received(:workouts_between)
    end
  end

  describe "the planned-workout headline" do
    before do
      stub_env("ANTHROPIC_API_KEY" => "key")
      allow(ActivityDescription::Llm).to receive(:planned_summary).and_return("2 hours of sweet spot")
    end

    it "summarizes the single case-sensitive name match" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs on the trainer"))
      allow(trainer_road).to receive(:planned_workouts).with(Date.new(2026, 7, 9))
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%" } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).to have_received(:planned_summary).with("2x20 @ 90%")
      expect(strava).to have_received(:update_activity!).with("s1", description: a_string_starting_with("🗓️ 2 hours of sweet spot"))
    end

    # The second run of an activity must not delete the line of the first one.
    it "keeps the line that Strava has when the LLM fails" do
      allow(ErrorReporter).to receive(:report_upstream)
      allow(ActivityDescription::Llm).to receive(:planned_summary).and_raise("overloaded")
      allow(strava).to receive(:activity).and_return({ name: "Gibbs", description: "🗓️ An older summary\n⚡️ Avg 1 W" })
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%" } ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: a_string_starting_with("🗓️ An older summary\n"))
    end

    it "removes the line when the activity no longer has a workout" do
      allow(strava).to receive(:activity).and_return({ name: "Gibbs", description: "🗓️ An older summary\n⚡️ Avg 1 W" })
      allow(trainer_road).to receive(:planned_workouts).and_return([])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!) { |_, fields| expect(fields[:description]).not_to include("🗓️") }
    end

    # ⚠️ Intervals.icu keeps the name of the first upload, thus a Garmin name can hide the name that
    # the Strava copy has.
    it "matches the Strava name when the Intervals.icu name differs" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Teton County Cycling"))
      allow(strava).to receive(:activity).and_return({ name: "Gibbs", description: nil })
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%" } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).to have_received(:planned_summary).with("2x20 @ 90%")
    end

    it "refuses a different workout in each of the two names" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Pettit"))
      allow(strava).to receive(:activity).and_return({ name: "Gibbs", description: nil })
      allow(trainer_road).to receive(:planned_workouts).and_return(
        [
          { name: "Gibbs", sport: "Cycling", description: "a" },
          { name: "Pettit", sport: "Cycling", description: "b" }
        ]
      )

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "skips the headline when the activity is shorter than the workout" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs on the trainer", moving_time: 3600))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%", duration_minutes: 90 } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "keeps the headline when the activity stops in the 5-minute cooldown buffer" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs on the trainer", moving_time: 3600))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%", duration_minutes: 65 } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).to have_received(:planned_summary).with("2x20 @ 90%")
    end

    it "keeps the headline when the activity is longer than the workout" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs on the trainer", moving_time: 7200))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%", duration_minutes: 60 } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).to have_received(:planned_summary).with("2x20 @ 90%")
    end

    it "is case-sensitive about the name match" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "gibbs on the trainer"))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20 @ 90%" } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "refuses ambiguous (multiple) matches" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs +1"))
      allow(trainer_road).to receive(:planned_workouts).and_return(
        [
          { name: "Gibbs", sport: "Cycling", description: "a" },
          { name: "Gibbs +1", sport: "Cycling", description: "b" }
        ]
      )

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "rejects sport-incompatible planned workouts" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs"))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Running", description: "tempo" } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "never offers a headline for swims" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(type: "OpenWaterSwim", name: "Ocean Swim", trainer: false))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Ocean Swim", sport: "Swimming", description: "long swim" } ])

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    it "degrades to no headline when the TrainerRoad fetch fails" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(name: "Gibbs"))
      allow(trainer_road).to receive(:planned_workouts).and_raise("feed down")

      expect { generator.generate!("i1") }.not_to raise_error
      expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
    end

    describe "with a paired Intervals.icu workout" do
      let(:run) { activity.merge(type: "Run", name: "Teton County Running", paired_event_id: 7) }
      let(:workout) { { name: "Long Run", sport: "Running", description: "65 minutes easy", duration_minutes: 60 } }

      before do
        allow(intervals).to receive(:activity!).and_return(run)
        allow(intervals).to receive(:planned_workout).with(7).and_return(workout)
      end

      it "summarizes the workout, with no regard to the names" do
        generator.generate!("i1")

        expect(ActivityDescription::Llm).to have_received(:planned_summary).with("65 minutes easy")
        expect(strava).to have_received(:update_activity!).with("s1", description: a_string_starting_with("🗓️ "))
      end

      it "summarizes the workout when the TrainerRoad fetch fails" do
        allow(trainer_road).to receive(:planned_workouts).and_raise("feed down")

        generator.generate!("i1")

        expect(ActivityDescription::Llm).to have_received(:planned_summary).with("65 minutes easy")
      end

      it "prefers the TrainerRoad workout" do
        allow(intervals).to receive(:activity!).and_return(run.merge(name: "Tempo 3"))
        allow(trainer_road).to receive(:planned_workouts)
          .and_return([ { name: "Tempo 3", sport: "Running", description: "3x10 tempo" } ])

        generator.generate!("i1")

        expect(ActivityDescription::Llm).to have_received(:planned_summary).once.with("3x10 tempo")
        expect(intervals).not_to have_received(:planned_workout)
      end

      it "skips the headline when the activity is shorter than the workout" do
        allow(intervals).to receive(:planned_workout).and_return(workout.merge(duration_minutes: 90))

        generator.generate!("i1")

        expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
      end

      it "skips the headline when the pair has a different sport" do
        allow(intervals).to receive(:planned_workout).and_return(workout.merge(sport: "Cycling"))

        generator.generate!("i1")

        expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
      end

      it "skips the headline when the event is not a workout" do
        allow(intervals).to receive(:planned_workout).and_return(nil)

        generator.generate!("i1")

        expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
      end

      it "degrades to no headline when the event fetch fails" do
        allow(intervals).to receive(:planned_workout).and_raise("gone")

        expect { generator.generate!("i1") }.not_to raise_error
        expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
      end
    end
  end

  describe "the lines of Zwift" do
    let(:zwift_ride) { activity.merge(type: "VirtualRide", source: "ZWIFT") }

    before { allow(intervals).to receive(:activity!).and_return(zwift_ride) }

    it "moves the map line to the top of the stat lines" do
      allow(strava).to receive(:activity).and_return(name: "Zwift - Pacer Group Ride", description: "🗺️ Waisted 8 in Watopia")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "🗺️ Waisted 8 in Watopia\n⚡️ Avg 200 W")
    end

    it "moves the level-up line into the stat lines" do
      allow(strava).to receive(:activity).and_return(name: "Zwift - Pacer Group Ride", description: "🎉 Leveled up today")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "🎉 Leveled up today\n⚡️ Avg 200 W")
    end

    it "keeps the text of the owner above it" do
      allow(strava).to receive(:activity).and_return(name: "Zwift - Pacer Group Ride", description: "Legs felt good\n🗺️ Waisted 8 in Watopia")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "Legs felt good\n\n🗺️ Waisted 8 in Watopia\n⚡️ Avg 200 W")
    end

    it "makes no PUT on a second run" do
      allow(strava).to receive(:activity).and_return(name: "Zwift - Pacer Group Ride", description: "🗺️ Waisted 8 in Watopia\n⚡️ Avg 200 W")

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end

    it "keeps a map line in the headline of an activity that is not from Zwift" do
      allow(intervals).to receive(:activity!).and_return(activity)
      allow(strava).to receive(:activity).and_return(name: "Morning Ride", description: "🗺️ Around the lake")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "🗺️ Around the lake\n\n⚡️ Avg 200 W")
    end
  end

  describe "the weather line" do
    let(:streams) do
      [
        { type: "time", data: (0..30).map { |minute| minute * 60 } },
        { type: "latlng", data: (0..30).map { |minute| 40.0 + (minute * 0.001) }, data2: Array.new(31, -105.0) }
      ]
    end
    let(:hours) do
      (13..15).map do |hour|
        { forecastStart: "2026-07-09T#{hour}:00:00Z", temperature: 18.0, temperatureApparent: 18.0, windSpeed: 5.0, cloudCover: 0.0,
          windDirection: 180, conditionCode: "Clear", daylight: true }
      end
    end

    before do
      allow(intervals).to receive(:activity_streams).with("i1", types: %w[latlng time]).and_return(streams)
      allow(WeatherKit).to receive(:hourly).and_return(hours)
      allow(GoogleAirQuality).to receive(:history).and_return(nil)
    end

    describe "more than one fact" do
      # 13:30 to 15:00: clear in the 14:00 hour, then rain in the 15:00 hour.
      let(:streams) do
        [
          { type: "time", data: (0..90).map { |minute| minute * 60 } },
          { type: "latlng", data: (0..90).map { |minute| 40.0 + (minute * 0.0001) }, data2: Array.new(91, -105.0) }
        ]
      end
      let(:hours) do
        (13..16).map do |hour|
          { forecastStart: "2026-07-09T#{hour}:00:00Z", temperature: 18.0, temperatureApparent: 18.0, windSpeed: 5.0, cloudCover: 0.0,
            windDirection: 180, conditionCode: hour >= 15 ? "Rain" : "Clear", daylight: true }
        end
      end

      before { allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false)) }

      it "writes the phrase of the LLM, and code writes each number and the emoji" do
        allow(ActivityDescription::Llm).to receive(:weather_conditions).and_return("Clear with a passing shower")

        generator.generate!("i1")

        expect(ActivityDescription::Llm).to have_received(:weather_conditions).with([ "Precipitation: rain, part of the time", "Sky: clear" ])
        expect(strava).to have_received(:update_activity!).with("s1", description: "☀️ Clear with a passing shower · 18°C · 5 km/h S wind\n⚡️ Avg 200 W")
      end

      it "writes the words of the code when the LLM gives nothing or fails" do
        allow(ActivityDescription::Llm).to receive(:weather_conditions).and_return(nil)
        generator.generate!("i1")

        allow(ActivityDescription::Llm).to receive(:weather_conditions).and_raise("timeout")
        generator.generate!("i1")

        expect(strava).to have_received(:update_activity!).with("s1", description: a_string_starting_with("☀️ Clear with some rain · 18°C")).twice
      end
    end

    it "never asks the LLM about a sky word alone" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false))
      allow(ActivityDescription::Llm).to receive(:weather_conditions)

      generator.generate!("i1")

      expect(ActivityDescription::Llm).not_to have_received(:weather_conditions)
    end

    it "never fetches weather for indoor activities" do
      generator.generate!("i1") # trainer: true

      expect(WeatherKit).not_to have_received(:hourly)
    end

    it "treats virtual types and Zwift sources as indoor" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: nil, type: "VirtualRide"))
      generator.generate!("i1")

      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: nil, source: "ZWIFT"))
      generator.generate!("i1")

      expect(WeatherKit).not_to have_received(:hourly)
    end

    # The weather line needs no LLM, thus it works with no ANTHROPIC_API_KEY.
    it "writes the emoji and the sentence of the WeatherKit data for outdoor activities" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false))

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "☀️ Clear · 18°C · 5 km/h S wind\n⚡️ Avg 200 W")
    end

    # A ski gets no planned headline, no power line, and no headwind.
    it "writes the weather and the Whoop strain of a nordic ski" do
      ski = activity.merge(type: "NordicSki", trainer: false, icu_average_watts: nil)
      allow(intervals).to receive(:activity!).and_return(ski)
      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(9.8).merge(activity_type: "Skiing") ])
      allow(trainer_road).to receive(:planned_workouts).and_return([ { name: "Morning Ride", sport: "Skiing", description: "Easy." } ])
      allow(ActivityDescription::Weather).to receive(:new).and_call_original

      generator.generate!("i1")

      expect(ActivityDescription::Weather).to have_received(:new).with(ski, streams, unit: :celsius, headwind: false, intervals: intervals)
      expect(strava).to have_received(:update_activity!).with("s1", description: "☀️ Clear · 18°C · 5 km/h S wind\n🔥 9.8 Whoop Strain")
    end

    it "measures the headwind of a bike ride and a run only" do
      allow(ActivityDescription::Weather).to receive(:new).and_call_original
      ride = activity.merge(trainer: false)
      run = activity.merge(type: "Run", trainer: false, icu_average_watts: nil)
      swim = activity.merge(type: "OpenWaterSwim", trainer: false, icu_average_watts: nil)

      [ ride, run, swim ].each do |each_activity|
        allow(intervals).to receive(:activity!).and_return(each_activity)
        generator.generate!("i1")
      end

      expect(ActivityDescription::Weather).to have_received(:new).with(ride, streams, unit: :celsius, headwind: true, intervals: intervals)
      expect(ActivityDescription::Weather).to have_received(:new).with(run, streams, unit: :celsius, headwind: true, intervals: intervals)
      expect(ActivityDescription::Weather).to have_received(:new).with(swim, streams, unit: :celsius, headwind: false, intervals: intervals)
    end

    # ⚠️ A line with no stat emoji would stay as text of the owner, and each run would add one more.
    it "replaces a weather line of a condition that config/conditions.yml does not have" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false))
      allow(WeatherKit).to receive(:hourly).and_return(hours.map { |hour| hour.merge(conditionCode: "Unknown") })
      line = "#{ActivityDescription::Weather::FALLBACK_EMOJI} Unknown · 18°C · 5 km/h S wind"
      allow(strava).to receive(:activity).and_return(name: "Morning Ride", description: "#{line}\n⚡️ Avg 200 W")

      generator.generate!("i1")

      expect(strava).not_to have_received(:update_activity!)
    end

    it "loses only the weather line when the sentence fails" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false))
      allow(ActivityDescription::WeatherSentence).to receive(:call).and_raise("boom")

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end

    it "loses only the weather line when WeatherKit has no data" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false))
      allow(WeatherKit).to receive(:hourly).and_return(nil)

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W")
    end
  end

  describe "streams" do
    it "renders the water-temperature line for open-water swims" do
      swim = activity.merge(type: "OpenWaterSwim", trainer: false, stream_types: %w[time temp], icu_average_watts: nil)
      allow(intervals).to receive(:activity!).and_return(swim)
      allow(intervals).to receive(:activity_streams).with("i1", types: %w[temp time]).and_return(
        [ { type: "temp", data: [ 15.0, 16.0, 17.0 ] } ]
      )

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "💧 Water temperature 16°C")
    end

    it "includes the heat-adaptation score from the wellness record" do
      allow(intervals).to receive(:wellness).with(Date.new(2026, 7, 9)).and_return({ CoreHeatAdaptationScore: 72 })

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: a_string_including("🌡️ 72% heat adapted"))
    end

    it "omits the heat-adaptation score for a ski" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(type: "NordicSki", icu_average_watts: nil))
      allow(intervals).to receive(:wellness).with(Date.new(2026, 7, 9)).and_return({ CoreHeatAdaptationScore: 72 })
      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(9.8).merge(activity_type: "Skiing") ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "🔥 9.8 Whoop Strain")
    end
  end

  describe "without an Anthropic key" do
    it "still composes the programmatic blocks" do
      allow(intervals).to receive(:activity!).and_return(activity.merge(trainer: false, name: "Gibbs"))
      allow(trainer_road).to receive(:planned_workouts)
        .and_return([ { name: "Gibbs", sport: "Cycling", description: "2x20" } ])

      allow(whoop).to receive(:workouts_between).and_return([ whoop_workout(10.0) ])

      generator.generate!("i1")

      expect(strava).to have_received(:update_activity!).with("s1", description: "⚡️ Avg 200 W\n🔥 10.0 Whoop Strain")
    end
  end
end
