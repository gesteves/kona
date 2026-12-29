require "uri"

# Connects a Strava athlete with the OAuth2 authorization code flow, writes the name and the
# description of an activity, and gives the monthly totals of the activity-stats widget.
#
# ⚠️ This integration WRITES to Strava. It reads the name and the description of an activity, to
# keep the words that the owner wrote there and to copy the name to Intervals.icu. It also reads the
# activities of the last month, and only their sums go to the public totals widget. No Strava data
# goes to an LLM.
# @see https://developers.strava.com/docs/authentication/
class Strava < ApplicationService
  AUTHORIZE_URL = "https://www.strava.com/oauth/authorize".freeze
  TOKEN_URL = "https://www.strava.com/oauth/token".freeze
  DEAUTHORIZE_URL = "https://www.strava.com/oauth/deauthorize".freeze
  API_URL = "https://www.strava.com/api/v3".freeze
  PROFILE_URL = "https://www.strava.com/athletes".freeze

  # The Strava `sport_type` values for each group of distances in the totals. An e-bike ride does
  # not count as cycling.
  SPORT_TYPES = {
    swim_distance: %w[Swim],
    bike_distance: %w[Ride VirtualRide GravelRide MountainBikeRide],
    run_distance:  %w[Run TrailRun VirtualRun]
  }.freeze

  # The largest page of the activity list that Strava permits.
  ACTIVITIES_PER_PAGE = 200
  # The most pages that #stats gets. One month never fills more than one page.
  MAX_ACTIVITY_PAGES = 5

  # ⚠️ The app has a read limit of 100 calls each 15 minutes and 1,000 each day. The totals stay in
  # the cache until the next local midnight, and the webhook deletes them at each activity event.
  # Thus they use one call each day and one after each event, and an outage uses at most 96.
  STATS_FAILURE_TTL = 15.minutes

  # The id of the webhook subscription, which `rake strava:subscribe` writes. The webhook accepts
  # only the events of this subscription.
  # ⚠️ This is a durable record with no other copy, thus `rake redis:export` names it. After a
  # flush, run `rake strava:subscribe` again: it finds the subscription that exists and stores its
  # id.
  SUBSCRIPTION_KEY = "strava:subscription_id".freeze

  # ⚠️ Strava permits an edit only of an activity that the read scope can see. Thus an activity that
  # only the athlete can see needs `activity:read_all`, and `activity:write` alone is not enough.
  # The athlete can clear a scope on the Strava authorization screen, thus the callback checks the
  # scopes that came back. `profile:write` is for POST /api/weight and POST /api/ftp.
  SCOPES = %w[activity:read_all activity:write profile:write].freeze

  # The seconds that each call to Strava can take. ⚠️ `connect!` runs in the OAuth callback, which
  # is a request with a 20-second rack-timeout.
  REQUEST_TIMEOUT = 10

  # An access token that expires within this time counts as expired. A token lasts 6 hours.
  REFRESH_MARGIN = 5.minutes

  # One refresh at a time. Strava can rotate the refresh token, thus a second refresh at the same
  # moment could POST a token that is no longer good.
  REFRESH_LOCK_KEY = "strava:refresh_lock".freeze
  REFRESH_LOCK_TTL = 30
  # The time that a second caller waits for the token of the refresh in progress.
  REFRESH_WAIT_ATTEMPTS = 30
  REFRESH_WAIT_INTERVAL = 0.5

  def initialize(credentials = StravaCredentials.fetch)
    @client_id = ENV["STRAVA_CLIENT_ID"]
    @client_secret = ENV["STRAVA_CLIENT_SECRET"]
    @credentials = credentials
  end

  # @param scope [String, nil] The comma-separated `scope` parameter of the callback.
  # @return [Boolean] True if the athlete granted each scope in SCOPES.
  def self.granted_scopes?(scope)
    (SCOPES - scope.to_s.split(",").map(&:strip)).empty?
  end

  # @return [String] The cache key of the monthly totals of one athlete.
  def self.stats_key(athlete_id) = "strava:stats:#{athlete_id}"

  # Deletes the monthly totals from the cache, thus the next request gets them again.
  def self.expire_stats(athlete_id) = $redis.del(stats_key(athlete_id))

  # @return [String, nil] The id of the webhook subscription of this app.
  def self.subscription_id = $redis.get(SUBSCRIPTION_KEY).presence

  # @return [Boolean] True if the Strava app credentials are available.
  def configured? = @client_id.present? && @client_secret.present?

  def connected? = configured? && @credentials.usable?

  def athlete_id = @credentials.athlete_id

  def athlete_name = @credentials.athlete_name

  # @return [String, nil] The name of the connected account, as the admin pages show it.
  def account_label = athlete_name

  # @return [Hash, nil] `{ code:, at: }` of the last refused refresh, or nil when the token is good.
  def refresh_error = @credentials.refresh_error

  # @return [String, nil] The public Strava profile of the connected athlete.
  def profile_url
    "#{PROFILE_URL}/#{athlete_id}" if athlete_id.present?
  end

  # The totals of the last month. The cache holds them until the next local midnight, or until
  # {expire_stats}.
  # @return [Hash, nil] The swim_distance, the bike_distance, and the run_distance in metres, and
  #   the total_activities, or nil when no athlete is connected or the code cannot get the
  #   activities.
  def stats
    return unless connected?

    # Use the zone of the current location, not the zone of the server. If you do not, the limits
    # of the window move by one day.
    now = Time.current.in_time_zone(Location.new.time_zone)
    # ⚠️ The window moves at local midnight, thus the totals must expire then.
    until_midnight = (now.end_of_day - now).ceil

    # The negative TTL is a delay: without it, an outage costs a full request on each page.
    cached_json(self.class.stats_key(athlete_id), expires_in: until_midnight, empty_expires_in: STATS_FAILURE_TTL) do
      # ⚠️ `safely` is inside the block. A timeout that leaves the block writes no failure marker.
      safely(context: "Strava monthly totals") do
        activities = fetch_month_activities(now)
        summarize_activities(activities) unless activities.nil?
      end
    end
  end

  # ⚠️ The redirect URI is not an environment variable, and the caller gives it from the request.
  # Strava checks only its host, against the Authorization Callback Domain of the app.
  # @param state [String] A value with no meaning. The callback compares it.
  # @return [String, nil] The authorization URL, or nil with no app credentials.
  def authorization_url(state, redirect_uri:)
    return unless configured?

    query = {
      client_id: @client_id,
      redirect_uri: redirect_uri,
      response_type: "code",
      approval_prompt: "auto",
      scope: SCOPES.join(","),
      state: state
    }

    "#{AUTHORIZE_URL}?#{URI.encode_www_form(query)}"
  end

  # Changes the authorization code into tokens, and stores them with the athlete.
  # @return [Boolean] True if the athlete is connected now.
  def connect!(code)
    return false unless configured?

    safely(fallback: false, context: "Strava token exchange") do
      token = post_json(
        TOKEN_URL,
        body: { client_id: @client_id, client_secret: @client_secret, code: code, grant_type: "authorization_code" },
        timeout: REQUEST_TIMEOUT
      )
      athlete = token&.dig(:athlete)
      next false if token.blank? || token[:refresh_token].blank? || athlete.blank?

      StravaCredentials.store_athlete(
        athlete_id: athlete[:id],
        athlete_name: [ athlete[:firstname], athlete[:lastname] ].compact_blank.join(" ").presence || athlete[:username],
        access_token: token[:access_token],
        refresh_token: token[:refresh_token],
        expires_at: token[:expires_at]
      )
      true
    end
  end

  # Tells Strava to revoke the access, then removes the stored tokens.
  #
  # ⚠️ It clears the store whether the revoke works or not: Strava can be away, and a disconnect
  # that the owner asked for must not depend on that.
  def disconnect!
    token = @credentials.access_token
    if token.present?
      safely(context: "Strava deauthorize") do
        HTTParty.post(DEAUTHORIZE_URL, body: { access_token: token }, timeout: REQUEST_TIMEOUT)
      end
    end
    nil
  ensure
    StravaCredentials.clear
  end

  # The name, the description, and the local start of one activity. The code reads no other field.
  # @param id [String, Integer] The Strava activity id.
  # @return [Hash] `{ name:, description:, start_date_local: }`.
  # @raise [StandardError] On a failure, thus the job does the work again.
  def activity(id)
    body = get_json!("#{API_URL}/activities/#{id}", headers: auth_headers, timeout: REQUEST_TIMEOUT)
    body.slice(:name, :description, :start_date_local)
  end

  # Updates the given fields of one activity. Each other field stays the same.
  # @param id [String, Integer] The Strava activity id.
  # @param fields [Hash] For example `name:` and `description:`.
  # @raise [StandardError] On a failure, thus the job does the work again.
  def update_activity!(id, **fields)
    put_json!(
      "#{API_URL}/activities/#{id}",
      body: fields.to_json,
      headers: auth_headers.merge("Content-Type" => "application/json"),
      timeout: REQUEST_TIMEOUT
    )
    nil
  end

  # Sets the weight of the athlete, in kilograms. This needs the `profile:write` scope.
  # @raise [ApplicationService::HttpError] On a failure. A 401 or a 403 means that the scope is
  #   absent.
  def update_athlete_weight!(kg)
    put_json!("#{API_URL}/athlete", body: { weight: kg }, headers: auth_headers, timeout: REQUEST_TIMEOUT)
    nil
  end

  # Sets the FTP of the athlete, in watts. This needs the `profile:write` scope.
  #
  # ⚠️ Strava documents `weight` only for this PUT, but it saves the FTP. The response gives a nil
  # `ftp`, thus do not read the response to check the write.
  # @raise [ApplicationService::HttpError] On a failure. A 401 or a 403 means that the scope is
  #   absent.
  def update_athlete_ftp!(watts)
    put_json!("#{API_URL}/athlete", body: { ftp: watts }, headers: auth_headers, timeout: REQUEST_TIMEOUT)
    nil
  end

  # Makes the webhook subscription of this app, or finds the one that exists, and stores its id.
  #
  # ⚠️ Strava permits ONE subscription for each app. It also GETs the callback with a challenge
  # before it answers, thus the app must already serve `/webhooks/strava` with the same
  # STRAVA_WEBHOOK_VERIFY_TOKEN.
  # @param callback_url [String] The public URL of `/webhooks/strava`.
  # @return [String] The id of the subscription.
  # @raise [RuntimeError] When a subscription for a different URL exists, or when Strava refuses.
  def subscribe!(callback_url)
    app = { client_id: @client_id, client_secret: @client_secret }
    existing = Array(get_json!("#{API_URL}/push_subscriptions", query: app, timeout: REQUEST_TIMEOUT)).first

    id =
      if existing.nil?
        verify_token = ENV["STRAVA_WEBHOOK_VERIFY_TOKEN"].presence
        raise "Set STRAVA_WEBHOOK_VERIFY_TOKEN first." if verify_token.nil?

        created = post_json!(
          "#{API_URL}/push_subscriptions",
          body: app.merge(callback_url: callback_url, verify_token: verify_token),
          timeout: REQUEST_TIMEOUT
        )
        created[:id]
      elsif existing[:callback_url] == callback_url
        existing[:id]
      else
        raise "Subscription #{existing[:id]} already uses #{existing[:callback_url]}. Delete it in Strava first."
      end

    $redis.set(SUBSCRIPTION_KEY, id.to_s)
    id.to_s
  end

  private

  # Gets each activity of the last month, page by page.
  # @param now [ActiveSupport::TimeWithZone] The current time in the zone of the location.
  # @return [Array<Hash>, nil] The activities, or nil if one page fails. A partial list would give
  #   totals that are too low.
  def fetch_month_activities(now)
    after = now.prev_month.beginning_of_day.to_i
    before = now.end_of_day.to_i
    # A refused refresh gives nil. The negative cache then waits STATS_FAILURE_TTL before the next try.
    token = access_token
    return if token.blank?

    headers = { "Authorization" => "Bearer #{token}" }

    activities = []
    (1..MAX_ACTIVITY_PAGES).each do |page|
      batch = get_json(
        "#{API_URL}/athlete/activities",
        query: { after: after, before: before, page: page, per_page: ACTIVITIES_PER_PAGE },
        headers: headers,
        timeout: REQUEST_TIMEOUT
      )
      return unless batch.is_a?(Array)

      activities.concat(batch)
      break if batch.size < ACTIVITIES_PER_PAGE
    end
    activities
  end

  # @return [Hash] The summary that #stats gives.
  def summarize_activities(activities)
    distances = Hash.new(0)
    total_activities = 0

    activities.each do |a|
      bucket, = SPORT_TYPES.find { |_, types| types.include?(a[:sport_type]) }
      next unless bucket

      distances[bucket] += a[:distance] || 0
      total_activities += 1
    end

    {
      swim_distance: distances[:swim_distance],
      bike_distance: distances[:bike_distance],
      run_distance: distances[:run_distance],
      total_activities: total_activities
    }
  end

  # @raise [RuntimeError] With no access token, thus the job does the work again.
  def auth_headers
    token = access_token
    raise "No Strava access token. Connect Strava on the Connected apps page." if token.blank?

    { "Authorization" => "Bearer #{token}" }
  end

  # A good access token. It refreshes the token when it is about to expire.
  # @return [String, nil]
  def access_token
    return unless connected?
    return @credentials.access_token unless @credentials.stale?(REFRESH_MARGIN)

    refresh_access_token
  end

  # Refreshes the access token under the lock. A second caller waits for the token of the first.
  # @return [String, nil] The new token, or nil when Strava refused it or the call failed.
  def refresh_access_token
    return wait_for_refreshed_token unless $redis.set(REFRESH_LOCK_KEY, "1", nx: true, ex: REFRESH_LOCK_TTL)

    begin
      # Another caller can complete a refresh between the read and the lock.
      current = StravaCredentials.fetch
      return current.access_token unless current.stale?(REFRESH_MARGIN)

      response = HTTParty.post(
        TOKEN_URL,
        body: {
          client_id: @client_id, client_secret: @client_secret,
          grant_type: "refresh_token", refresh_token: current.refresh_token
        },
        timeout: REQUEST_TIMEOUT
      )

      unless response.success?
        Rails.logger.warn("Failed to refresh the Strava token (HTTP #{response.code}).")
        report_upstream_error("HTTP #{response.code}", context: "Strava token refresh", status: response.code)
        StravaCredentials.record_refresh_error(response.code)
        return
      end

      token = JSON.parse(response.body, symbolize_names: true)
      StravaCredentials.store_tokens(
        access_token: token[:access_token], refresh_token: token[:refresh_token], expires_at: token[:expires_at]
      )
      @credentials = StravaCredentials.fetch
      token[:access_token]
    ensure
      $redis.del(REFRESH_LOCK_KEY)
    end
  rescue StandardError => e
    Rails.logger.error("Error refreshing the Strava token: #{e}")
    report_upstream_error(e, context: "Strava token refresh")
    nil
  end

  # @return [String, nil] The token of the refresh in progress, or nil if it does not come in time.
  def wait_for_refreshed_token
    REFRESH_WAIT_ATTEMPTS.times do
      sleep(REFRESH_WAIT_INTERVAL)
      current = StravaCredentials.fetch
      return current.access_token unless current.stale?(REFRESH_MARGIN)
    end

    Rails.logger.warn("Timed out waiting for a concurrent Strava token refresh.")
    nil
  end
end
