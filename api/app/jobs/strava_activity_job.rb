# Finds the Intervals.icu activity of a new Strava activity, then adds its description job, the job
# that copies its name to Intervals.icu, and the route job for a Zwift activity.
#
# Strava sends the webhook before Intervals.icu has the activity, or before Intervals.icu knows its
# Strava id. Thus a miss raises, and the job tries again with the usual waits of Sidekiq, which
# start at approximately 15 seconds, for the 24 hours of ApplicationJob. When those 24 hours end, the
# activity gets the name correction of StravaNameJob and no description.
class StravaActivityJob < ApplicationJob
  # The Intervals.icu activity is not there yet. ⚠️ Bugsnag discards it, because a miss is the normal
  # wait. Refer to config/initializers/bugsnag.rb.
  class ActivityNotSynced < StandardError; end

  sidekiq_retries_exhausted do |msg, exception|
    strava_id = msg["args"].first
    Rails.logger.warn("Strava activity #{strava_id}: no description, name correction only (#{exception.message})")
    StravaNameJob.perform_async(strava_id)
  end

  # @param event_time [Integer] The Unix time of the event.
  def perform(strava_id, event_time)
    day = Time.at(event_time.to_i).in_time_zone(Location.new.time_zone).to_date
    activity = Intervals.new.activities!(oldest: day - 2, newest: day + 1)
                        .find { |candidate| candidate[:strava_id].to_s == strava_id.to_s }
    raise ActivityNotSynced, "Intervals.icu has no activity with Strava id #{strava_id} yet" if activity.nil?

    ActivityDescriptionJob.perform_async(activity[:id])
    # ⚠️ A new activity makes no update event, thus the webhook does not add this job for it.
    IntervalsNameJob.perform_async(strava_id.to_s)
    ZwiftRouteJob.perform_async(activity[:id]) if ActivityDescription::Generator.zwift?(activity)
  end
end
