# Reads and writes the Intervals.icu data of the athlete: the profile and the location, the
# wellness records, and the activity descriptions.
class Intervals < ApplicationService
  INTERVALS_ICU_API_URL = "https://intervals.icu/api/v1"

  # The largest GPX file that #activity_gpx keeps. It is the same limit as one upload on the Course
  # maps page.
  GPX_MAX_BYTES = 25.megabytes

  # The timeout of #scheduled_workouts. That call runs in a request with a 20-second rack-timeout,
  # after the TrainerRoad feed, which can use 10 seconds of it.
  CALENDAR_TIMEOUT = 5

  def initialize
    @athlete_id = ENV["ICU_ATHLETE_ID"]
    @api_key = ENV["ICU_API_KEY"]
  end

  # The temperature unit that the athlete prefers. The cache holds it for an hour. An athlete with
  # the fahrenheit flag, or with the `feet` measurement preference, gets fahrenheit. Each other
  # athlete gets celsius.
  # @return [Symbol] :celsius or :fahrenheit.
  def temperature_unit
    cached = cached_json("intervals.icu:temperature_unit:#{@athlete_id}", expires_in: 1.hour) do
      athlete = get_json!("#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}", basic_auth: auth)
      if athlete[:fahrenheit] || athlete[:measurement_preference] == "feet"
        "fahrenheit"
      else
        "celsius"
      end
    end
    cached.to_sym
  rescue StandardError => e
    Rails.logger.warn("Intervals: failed to fetch temperature unit, falling back to celsius: #{e.message}")
    :celsius
  end

  # The distance unit that the athlete prefers, for the share cards. The cache holds it for an hour.
  # @return [Symbol] :metric or :imperial. It is :metric on an error.
  def distance_unit
    preference = safely("Intervals.icu", context: "distance_unit") do
      cached_json("intervals.icu:distance_unit:#{@athlete_id}", expires_in: 1.hour) do
        { unit: athlete_profile[:measurement_preference] == "feet" ? "imperial" : "metric" }
      end
    end
    (preference&.dig(:unit) || "metric").to_sym
  end

  # Gets the raw activity list for a date range, and the range includes both dates. No cache
  # holds it, because the caller compares it with a workout that just ended.
  # @raise [ApplicationService::HttpError] If it fails, thus the job runs again.
  def activities!(oldest:, newest:)
    get_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/activities",
      query: { oldest: oldest.to_s, newest: newest.to_s },
      basic_auth: auth
    )
  end

  # The most activities to read from one search.
  SEARCH_LIMIT = 200

  # Finds the activities whose name has each word of a text, in each order and in each case.
  #
  # ⚠️ The search of Intervals.icu is approximate, for example "alcatraz" also finds "Lachat". Thus
  # this reads many results and keeps the exact ones.
  # @param text [String]
  # @return [Array<Hash>] A summary of each activity: the id, the name, the type, the date, and the
  #   times.
  # @raise [ApplicationService::HttpError] If it fails.
  def search_activities!(text)
    words = searchable(text).split
    return [] if words.empty?

    get_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/activities/search",
      query: { q: text, limit: SEARCH_LIMIT },
      basic_auth: auth
    ).select { |activity| words.all? { |word| searchable(activity[:name]).include?(word) } }
  end

  # The A, B, and C races of the calendar on a date. The cache holds them for 5 minutes, and an
  # empty answer too, because a date with no race is the usual answer.
  # @param date [Date] The local date.
  # @return [Array<Hash>] The raw events, with `name`, `type`, and `distance`.
  # @raise [ApplicationService::HttpError] If it fails.
  def race_events(date)
    events = cached_json("intervals.icu:races:#{@athlete_id}:#{date}", expires_in: 5.minutes, empty_expires_in: 5.minutes) do
      get_json!(
        "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/events",
        query: { oldest: date.to_s, newest: date.to_s, category: "RACE_A,RACE_B,RACE_C" },
        basic_auth: auth
      )
    end
    Array(events)
  end

  # The workouts and the races of the calendar on a date, for the rest-day check of the widgets. The
  # cache holds them for 5 minutes, and an empty answer too, because a rest day is a usual answer.
  #
  # ⚠️ A race counts here. Race day must not read as a rest day on the public site.
  # @param date [Date] The local date.
  # @return [Array<Hash>] Hashes with :name and :type.
  # @raise [ApplicationService::HttpError] If it fails.
  def scheduled_workouts(date)
    events = cached_json("intervals.icu:scheduled:#{@athlete_id}:#{date}", expires_in: 5.minutes, empty_expires_in: 5.minutes) do
      get_json!(
        "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/events",
        query: { oldest: date.to_s, newest: date.to_s, category: "WORKOUT,RACE_A,RACE_B,RACE_C" },
        basic_auth: auth,
        timeout: CALENDAR_TIMEOUT
      ).map { |event| event.slice(:name, :type) }
    end
    Array(events)
  end

  # One planned workout of the calendar, in the shape of TrainerRoad#planned_workouts.
  # @param event_id [Integer] The `paired_event_id` of an activity.
  # @return [Hash, nil] A hash with :name, :sport, :description, and :duration_minutes, or nil when
  #   the event is not a workout, for example a race or a note.
  # @raise [ApplicationService::HttpError] If it fails.
  def planned_workout(event_id)
    event = get_json!("#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/events/#{event_id}", basic_auth: auth)
    return unless event[:category] == "WORKOUT"

    {
      name: event[:name],
      sport: ActivityMatcher.normalize_type(event[:type]),
      description: event[:description].presence,
      duration_minutes: event[:moving_time] && (event[:moving_time] / 60.0).round
    }
  end

  # @return [Hash] One raw activity.
  # @raise [ApplicationService::HttpError] If it fails.
  def activity!(activity_id)
    activity = get_json!("#{INTERVALS_ICU_API_URL}/activity/#{activity_id}", basic_auth: auth)
    activity[:id] ||= activity_id
    activity
  end

  # Updates part of one activity. Only the given fields change. The key of a custom field is its
  # CamelCase code.
  # @raise [ApplicationService::HttpError] If it fails. A 422 means that a custom field is absent.
  def update_activity!(activity_id, fields)
    put_json!(
      "#{INTERVALS_ICU_API_URL}/activity/#{activity_id}",
      body: fields.to_json,
      headers: { "Content-Type" => "application/json" },
      basic_auth: auth
    )
  end

  # Gets the activity streams by type. The code makes the query string itself, because
  # Intervals.icu needs more than one plain `types` parameter, and HTTParty would write `types[]`.
  # @param types [Array<String>] The stream types to get.
  # @return [Array<Hash>, nil] The { type:, data: } objects, or nil. Not each activity has them.
  def activity_streams(activity_id, types:)
    query_string = types.map { |type| "types=#{type}" }.join("&")
    safely("Intervals.icu", context: "activity_streams") do
      get_json!("#{INTERVALS_ICU_API_URL}/activity/#{activity_id}/streams?#{query_string}", basic_auth: auth)
    end
  end

  # Gets the weather summary of the full activity. It has fields that the activity does not have:
  # the wind range, the highest gust, and the showers. The wind is in m/s.
  # @return [Hash, nil] The summary, or nil on an error.
  def activity_weather_summary(activity_id)
    safely("Intervals.icu", context: "activity_weather_summary") do
      get_json!("#{INTERVALS_ICU_API_URL}/activity/#{activity_id}/weather-summary", basic_auth: auth)
    end
  end

  # Gets the GPX file that Intervals.icu makes for an activity. Intervals.icu refuses an activity
  # that came from Strava, and an activity with no GPS data.
  # ⚠️ It follows no redirect, because each hop would get the API key.
  # @return [String, nil] The GPX document, or nil on a failure or for a file past GPX_MAX_BYTES.
  def activity_gpx(activity_id)
    download("#{INTERVALS_ICU_API_URL}/activity/#{activity_id}/gpx-file", max_bytes: GPX_MAX_BYTES, limit: 0, basic_auth: auth)&.dig(:body)
  end

  # The wellness record of a date. The keys have no underscores, because a custom field is
  # CamelCase.
  # @param date [Date, String] The date, as YYYY-MM-DD.
  # @return [Hash, nil] The record, or nil on an error, because its one caller must never stop the
  #   generation of a description.
  def wellness(date)
    safely("Intervals.icu", context: "wellness") do
      get_json!("#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/wellness/#{date}", basic_auth: auth)
    end
  end

  # Updates part of the wellness record of a date. Only the given fields change.
  # @param date [Date, String] The id of the record, as YYYY-MM-DD.
  # @raise [ApplicationService::HttpError] If it fails. A 422 means that a custom field is absent.
  def update_wellness!(date, fields)
    put_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/wellness/#{date}",
      body: fields.to_json,
      headers: { "Content-Type" => "application/json" },
      basic_auth: auth
    )
  end

  # Updates part of the sport settings of one activity type. Only the given fields change.
  # @param type [String] An activity type, for example "Ride". Intervals.icu finds the settings that
  #   include it.
  # @raise [ApplicationService::HttpError] If it fails.
  def update_sport_settings!(type, fields)
    put_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/sport-settings/#{type}?recalcHrZones=false",
      body: fields.to_json,
      headers: { "Content-Type" => "application/json" },
      basic_auth: auth
    )
  end

  # The profile of the athlete, read new each time. The location sync reads it to decide if a
  # write is necessary, thus no cache must hold it.
  # @raise [ApplicationService::HttpError] If it fails, thus the sync job runs again.
  def athlete_profile
    get_json!("#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}", basic_auth: auth)
  end

  # Updates the profile location of the athlete. It sends only the fields that are not nil, thus
  # an update of one part never removes a field that the code did not find.
  # @raise [ApplicationService::HttpError] If it fails.
  def update_athlete_profile(city: nil, state: nil, country: nil, timezone: nil)
    fields = { city: city, state: state, country: country, timezone: timezone }.compact
    put_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}",
      body: fields.to_json,
      headers: { "Content-Type" => "application/json" },
      basic_auth: auth
    )
  end

  # The weather-forecast locations of the athlete, read new each time, for the read-before-write
  # comparison of the location sync.
  # @return [Array<Hash>] The locations. It is empty if there are none.
  # @raise [ApplicationService::HttpError] If it fails.
  def weather_config
    response = get_json!("#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/weather-config", basic_auth: auth)
    response&.dig(:forecasts) || []
  end

  # Replaces the weather-forecast locations of the athlete.
  # @raise [ApplicationService::HttpError] If it fails.
  def update_weather_config(forecasts)
    put_json!(
      "#{INTERVALS_ICU_API_URL}/athlete/#{@athlete_id}/weather-config",
      body: { forecasts: forecasts }.to_json,
      headers: { "Content-Type" => "application/json" },
      basic_auth: auth
    )
  end

  private

  # @return [String] A text with no case and no accents, to compare.
  def searchable(text) = I18n.transliterate(text.to_s).downcase

  # The HTTP Basic credentials: the user name is the text "API_KEY", and the password is the key.
  def auth
    { username: "API_KEY", password: @api_key }
  end
end
