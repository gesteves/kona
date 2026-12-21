module Webhooks
  # Takes the Strava webhook events. Each activity event deletes the cached monthly totals, and a new
  # activity also starts the description of that activity.
  #
  # ⚠️ Strava does not sign an event. Thus the code accepts only the events of our subscription and
  # of the connected athlete, and it uses only the id and the time of the event: the job reads each
  # other value from Intervals.icu. A forged event can then only start the description of one of our
  # own activities again. The ids of `ours?` are not secrets, thus `accept?` also limits the jobs.
  #
  # ⚠️ Strava waits 2 seconds for the answer, thus this only adds a job to the queue.
  # @see https://developers.strava.com/docs/webhooks/
  class StravaController < BaseController
    # The wait before the job looks for the activity. Strava sends the event before Intervals.icu
    # has the activity, thus a job at once would almost always miss and wait for a retry.
    INTERVALS_DELAY = 30.seconds

    # The most new activities in one hour. Each one can retry for 24 hours, thus with no limit a
    # sender of forged events could fill Redis and the queue.
    MAX_NEW_PER_HOUR = 30

    # How long the code remembers the id of a new activity, thus each activity starts one job only.
    SEEN_TTL = 1.day

    # GET /webhooks/strava
    #
    # The challenge that Strava sends when `rake strava:subscribe` makes the subscription.
    def show
      expected = ENV["STRAVA_WEBHOOK_VERIFY_TOKEN"].to_s
      unless params["hub.mode"] == "subscribe" && expected.present? &&
             ActiveSupport::SecurityUtils.secure_compare(params["hub.verify_token"].to_s, expected)
        return head :forbidden
      end

      render json: { "hub.challenge" => params["hub.challenge"] }
    end

    # POST /webhooks/strava
    def create
      event = parse_event
      return head :bad_request if event.nil?
      return head :forbidden unless ours?(event)

      # Each aspect: a new, a changed, or a deleted activity can change the totals. Our own PUT
      # also makes an update event, but a delete of a cache key cannot loop.
      Strava.expire_stats(event["owner_id"]) if event["object_type"] == "activity"

      # ⚠️ A `create` only. Our own PUT of the name and the description makes an `update` event, and
      # a handler of that event would loop. An `athlete` event is ignored too: a forged
      # deauthorization would remove the connection, and a true one shows on the Connected apps
      # card at the next token refresh.
      if event["object_type"] == "activity" && event["aspect_type"] == "create" && accept?(event["object_id"])
        Rails.logger.info("Strava webhook: new activity #{event['object_id']}")
        StravaActivityJob.perform_in(INTERVALS_DELAY, event["object_id"].to_s, event["event_time"])
      end

      head :ok
    end

    private

    # @return [Hash, nil] The event, or nil for a body that is not JSON or that has the wrong shape.
    def parse_event
      event = JSON.parse(request.raw_post)
      return unless event.is_a?(Hash)
      return unless %w[object_id owner_id subscription_id event_time].all? { |key| event[key].is_a?(Integer) }
      return unless event["object_type"].is_a?(String) && event["aspect_type"].is_a?(String)

      event
    rescue JSON::ParserError
      nil
    end

    # ⚠️ It counts the event before it writes the id, thus the limit also applies to the number of
    # the keys.
    # @param activity_id [Integer] The Strava id of a new activity.
    # @return [Boolean] True for the first event of an activity, below the limit of the hour.
    def accept?(activity_id)
      hour = "strava:new_activities:#{Time.now.to_i / 1.hour.to_i}"
      count, = $redis.multi do |tx|
        tx.incr(hour)
        tx.expire(hour, 1.hour.to_i)
      end
      if count > MAX_NEW_PER_HOUR
        Rails.logger.warn("Strava webhook: too many new activities in one hour, ignored #{activity_id}")
        return false
      end

      $redis.set("strava:new_activity:#{activity_id}", "1", nx: true, ex: SEEN_TTL.to_i)
    end

    # @return [Boolean] True for an event of our subscription and of the connected athlete.
    def ours?(event)
      subscription_id = Strava.subscription_id
      athlete_id = StravaCredentials.fetch.athlete_id

      subscription_id.present? && athlete_id.present? &&
        event["subscription_id"].to_s == subscription_id &&
        event["owner_id"].to_s == athlete_id
    end
  end
end
