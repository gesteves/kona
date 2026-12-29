module ActivityDescription
  # Finds the planned workout of an activity. It comes from TrainerRoad, or from the Intervals.icu
  # calendar when TrainerRoad has no match. The description generator and the share cards use it.
  class PlannedWorkout
    include Isolation

    # The most that a planned workout can be longer than the activity, and the code still counts
    # the workout as complete. The cooldown at the end is optional, thus a ride that stops in it is
    # still the full workout.
    COMPLETION_BUFFER_MINUTES = 5

    # @param intervals [Intervals]
    # @param trainer_road [Proc] Gives the TrainerRoad service. It is a Proc because it needs the
    #   timezone of the athlete, and a failure to get that must remove the TrainerRoad match only.
    def initialize(intervals:, trainer_road:)
      @intervals = intervals
      @trainer_road = trainer_road
    end

    # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
    # @param names [Array<String, nil>] Each name of the activity. ⚠️ Intervals.icu keeps the name of
    #   the first upload that it gets, thus its name and the Strava name can be different.
    # @return [Hash, nil] The workout, in the shape of TrainerRoad#planned_workouts.
    def find(activity, names: [ activity[:name] ])
      sport = ActivityMatcher.normalize_type(activity[:type])
      trainer_road_workout(activity, sport, names.compact_blank.uniq) || paired_workout(activity, sport)
    end

    # Tells if the activity is long enough to be the full planned workout. An activity that is
    # longer is fine: the athlete continued after the workout ended. It gives true when either
    # duration is absent, thus a workout with no duration keeps its headline.
    def completed?(activity, workout)
      planned_minutes = workout[:duration_minutes]
      actual_seconds = activity[:moving_time] || activity[:elapsed_time]
      return true if planned_minutes.nil? || actual_seconds.nil?
      return true if actual_seconds >= (planned_minutes - COMPLETION_BUFFER_MINUTES) * 60

      log_info("activity #{activity[:id]} is #{(actual_seconds / 60.0).round} min against the #{planned_minutes} min workout #{workout[:name].inspect} — no headline")
      false
    end

    private

    # The one TrainerRoad workout whose name is in a name of the activity, with the same characters
    # and the same case.
    # @return [Hash, nil] Nil with no match, and with more than one match.
    def trainer_road_workout(activity, sport, names)
      return if names.empty?

      matches = planned_workouts_for(activity).select do |workout|
        workout[:sport].present? &&
          ActivityMatcher.compatible_types?(sport, workout[:sport]) &&
          workout[:name].present? &&
          names.any? { |name| name.include?(workout[:name]) }
      end
      return matches.first if matches.one?

      if matches.empty?
        log_info("no TR planned workout name appears in activity names #{names.inspect}")
      else
        log_warn("ambiguous TR name match for activity names #{names.inspect}: #{matches.map { |m| m[:name] }.join(', ')} — refusing to pick")
      end
      nil
    end

    # The workout of the Intervals.icu calendar that Intervals.icu paired with the activity.
    # ⚠️ It does not compare the names. A planned run has a general name, for example "Long Run", and
    # Garmin gives an outdoor run the name of its location.
    # @return [Hash, nil] Nil with no pair, with a pair of a different sport, and when the fetch
    #   fails.
    def paired_workout(activity, sport)
      event_id = activity[:paired_event_id]
      if event_id.blank?
        log_info("activity #{activity[:id]} has no paired Intervals.icu workout")
        return
      end

      workout = swallow("Intervals.icu planned workout") { @intervals.planned_workout(event_id) }
      workout if workout && ActivityMatcher.compatible_types?(sport, workout[:sport])
    end

    # @return [Array<Hash>] The planned workouts for the local date of the activity. It is empty
    #   when there is no feed in the configuration or when the fetch fails.
    def planned_workouts_for(activity)
      swallow("TrainerRoad planned workouts", fallback: []) do
        date = ActivityMatcher.local_date(activity)
        next [] if date.nil?

        @trainer_road.call.planned_workouts(date) || []
      end
    end
  end
end
