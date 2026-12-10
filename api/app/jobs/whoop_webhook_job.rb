# Acts on a Whoop webhook event that the app checked: for a workout, it adds the description job of
# the activity that matches. The description job writes the full description again at each run,
# thus the retries from the parent class are safe.
class WhoopWebhookJob < ApplicationJob
  # @param event_type [String] For example "workout.updated", "sleep.updated", or
  #   "recovery.updated".
  # @param resource_id [String] The resource UUID of the event. It is a sleep UUID for a sleep event
  #   and for a recovery event.
  # @param trace_id [String] The trace id of Whoop, to find the related lines in the log.
  def perform(event_type, resource_id, trace_id)
    WhoopWebhookProcessor.new.process(event_type, resource_id)
    Rails.logger.info("Whoop webhook processed: #{event_type} (id=#{resource_id}, trace=#{trace_id})")
  end
end
