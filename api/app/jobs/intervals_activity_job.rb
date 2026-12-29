# Copies the name and the description of a Strava activity to its Intervals.icu activity. Intervals.icu
# does not always see a change in Strava.
#
# The Strava webhook adds it to the queue for each update event, and ActivityDescription::Generator
# after its own PUT. It reads the current text from Strava at each run, thus a retry is safe.
# ⚠️ It must never write to Strava: that write makes an update event, and the event adds this job again.
class IntervalsActivityJob < ApplicationJob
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
      Rails.logger.info("Strava activity #{strava_id}: Strava is not connected — no copy to Intervals.icu")
      return
    end

    source = strava.activity(strava_id)
    intervals = Intervals.new
    activity = find_activity(intervals, strava_id, ActivityMatcher.local_date(source))

    # ⚠️ An empty description is a value: the owner deleted the text. An empty name is not.
    fields = { name: source[:name].presence, description: source[:description].to_s }.compact
    fields.reject! { |key, value| activity[key].to_s == value }
    return if fields.empty?

    intervals.update_activity!(activity[:id], fields)
    Rails.logger.info("Intervals.icu activity #{activity[:id]} (Strava #{strava_id}): updated #{fields.keys.join(', ')}")
  rescue ApplicationService::HttpError => e
    raise unless PERMANENT_STATUSES.include?(e.status)

    raise PermanentError, "Copy of Strava activity #{strava_id} to Intervals.icu: #{e.message}"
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
