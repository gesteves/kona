# Copies the name of a Strava activity to its Intervals.icu activity, which can have the name that
# Garmin gave it. Intervals.icu does not always see the name in Strava.
#
# StravaActivityJob adds it to the queue for a new activity, and the Strava webhook for each update
# event. It reads the current name from Strava at each run, thus a retry is safe.
# ⚠️ It must never write to Strava: that write makes an update event, and the event adds this job again.
class IntervalsNameJob < ApplicationJob
  # The wait before the job runs. Intervals.icu gets the same event, thus it can make the change first.
  DELAY = 30.seconds

  # The answers that no retry can correct: a credential that is not valid, a scope that is absent, or
  # an activity that is gone.
  PERMANENT_STATUSES = [ 401, 403, 404 ].freeze

  # @param strava_id [String] The Strava activity id.
  # @raise [StravaActivityJob::ActivityNotSynced] When Intervals.icu does not have the activity yet.
  # @raise [PermanentError] On an answer in PERMANENT_STATUSES.
  def perform(strava_id)
    strava = Strava.new
    unless strava.connected?
      Rails.logger.info("Strava activity #{strava_id}: Strava is not connected — no rename in Intervals.icu")
      return
    end

    source = strava.activity(strava_id)
    intervals = Intervals.new
    activity = find_activity(intervals, strava_id, ActivityMatcher.local_date(source))

    name = source[:name]
    return if name.blank? || name == activity[:name]

    intervals.update_activity!(activity[:id], { name: name })
    Rails.logger.info("Intervals.icu activity #{activity[:id]} (Strava #{strava_id}): renamed to #{name.inspect}")
  rescue ApplicationService::HttpError => e
    raise unless PERMANENT_STATUSES.include?(e.status)

    raise PermanentError, "Name of Strava activity #{strava_id} to Intervals.icu: #{e.message}"
  end

  private

  # @param date [Date] The local date of the activity. The event has only the time of the change, and
  #   the owner can change an old activity.
  # @return [Hash] The raw Intervals.icu activity.
  def find_activity(intervals, strava_id, date)
    intervals.activities!(oldest: date - 1, newest: date + 1)
             .find { |candidate| candidate[:strava_id].to_s == strava_id.to_s } ||
      raise(StravaActivityJob::ActivityNotSynced, "Intervals.icu has no activity with Strava id #{strava_id} yet")
  end
end
