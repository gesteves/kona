# Starts the Claude Code routine that analyzes a completed swim, ride, or run, one time for each
# activity.
#
# Two paths add it to the queue: StravaActivityJob with a DELAY, and the Whoop webhook at once
# when Whoop scores the workout. The first run claims a Redis key, and the later run does nothing.
class WorkoutAnalysisJob < ApplicationJob
  # The sports that get an analysis.
  SPORTS = %w[Cycling Running Swimming].freeze

  # The wait on the Strava path. A Whoop score in this time starts the analysis earlier.
  DELAY = 30.minutes

  # The maximum age of an activity at the enqueue. A Whoop edit to an old workout then starts
  # nothing.
  RECENT = 2.days

  # The time for which the key stops a second analysis of one activity.
  FIRED_TTL = 30.days

  # The answers that no retry can correct: a token that is not valid, or a routine that is gone.
  PERMANENT_STATUSES = [ 401, 403, 404 ].freeze

  # Adds the job to the queue for a recent swim, ride, or run, if the routine has a configuration.
  # @param activity [Hash] The raw Intervals.icu activity, with `id`, `type`, and `start_date`.
  # @param delay [ActiveSupport::Duration, nil] The wait before the run. Nil runs it at once.
  def self.enqueue(activity, delay: nil)
    return unless WorkoutAnalysisRoutine.new.configured?
    return unless SPORTS.include?(ActivityMatcher.normalize_type(activity[:type]))

    start = ActivityMatcher.start_time(activity)
    return if start.nil? || start < RECENT.ago

    delay ? perform_in(delay, activity[:id].to_s) : perform_async(activity[:id].to_s)
  end

  # @param activity_id [String] The Intervals.icu activity id.
  # @raise [PermanentError] On an answer in PERMANENT_STATUSES.
  def perform(activity_id)
    key = "workout_analysis:fired:#{activity_id}"
    return unless $redis.set(key, jid.to_s, nx: true, ex: FIRED_TTL.to_i)

    # ⚠️ The endpoint has no idempotency key. Thus a timeout after Anthropic accepted the call
    # starts a second analysis at the retry.
    begin
      WorkoutAnalysisRoutine.new.fire!(activity_id)
    rescue StandardError
      $redis.del(key)
      raise
    end

    Rails.logger.info("Workout analysis started for activity #{activity_id}")
  rescue ApplicationService::HttpError => e
    raise unless PERMANENT_STATUSES.include?(e.status)

    raise PermanentError, "Activity #{activity_id}: #{e.message}"
  end
end
