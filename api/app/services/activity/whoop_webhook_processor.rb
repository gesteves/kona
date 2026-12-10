# Adds an ActivityDescriptionJob to the queue for a Whoop workout. A workout.updated event finds the
# Intervals.icu activity of the workout, and the job then writes the description of that activity
# to Strava. The code ignores each other event type.
#
# ⚠️ Domestique writes the Whoop data to Intervals.icu. Do not add an Intervals.icu write here.
class WhoopWebhookProcessor
  # The start of each log line of this processor, for a grep.
  LOG_PREFIX = "Whoop webhook:"

  def initialize(whoop: Whoop.new, intervals: Intervals.new, location: Location.new)
    @whoop = whoop
    @intervals = intervals
    @location = location
  end

  # @param event_type [String] The Whoop event type, for example "workout.updated".
  # @param resource_id [String] The resource UUID of the event.
  def process(event_type, resource_id)
    if event_type == "workout.updated"
      process_workout_updated(resource_id)
    else
      log_info("#{event_type} #{resource_id}: nothing to do")
    end
  end

  private

  def process_workout_updated(workout_id)
    workout = @whoop.get_workout(workout_id)
    if workout.nil?
      log_info("workout.updated #{workout_id} not found or not SCORED yet — skipping")
      return
    end

    workout_date = workout[:start_time].in_time_zone(timezone).to_date
    match = matching_activity(workout, workout_date)
    return if match.nil?

    enqueue_description(match, workout)
  end

  # Finds the Intervals.icu activity for a Whoop workout. It searches the date of the workout and
  # one day at each side, for the timezone limits and for a workout through the night.
  # @return [Hash, nil] The activity, or nil if nothing matches.
  def matching_activity(workout, workout_date)
    candidates = @intervals.activities!(oldest: workout_date - 1, newest: workout_date + 1)
    match = candidates.find { |candidate| ActivityMatcher.matches?(candidate, workout) }
    log_info("workout.updated #{workout[:id]}: no matching Intervals.icu activity on #{workout_date} — skipping") if match.nil?
    match
  end

  # Adds the description job to the queue for an activity that matches, but only for a sport in
  # Generator::ELIGIBLE_SPORTS. Only the activity id goes to the job: the generator gets the strain
  # from Whoop itself, thus the run from the Strava webhook gets it too.
  def enqueue_description(match, workout)
    match_type = ActivityMatcher.normalize_type(match[:type])
    unless ActivityDescription::Generator::ELIGIBLE_SPORTS.include?(match_type)
      log_info("workout.updated #{workout[:id]} → activity #{match[:id]}: type=#{match_type} is not swim/bike/run/ski — skipping auto-description")
      return
    end

    ActivityDescriptionJob.perform_async(match[:id])
  end

  def timezone
    @timezone ||= @location.time_zone
  end

  def log_info(message)
    Rails.logger.info("#{LOG_PREFIX} #{message}")
  end
end
