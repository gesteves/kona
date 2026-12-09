# Starts the Claude Code routine that analyzes a completed workout. The routine gets only the
# Intervals.icu id, and it reads each other value itself.
class WorkoutAnalysisRoutine < ApplicationService
  API_VERSION = "2023-06-01".freeze
  BETA = "experimental-cc-routine-2026-04-01".freeze
  TIMEOUT = 15

  # @param url [String, nil] The fire URL of the routine, from the Claude dashboard.
  # @param token [String, nil] The bearer token of the routine.
  def initialize(url: ENV["WORKOUT_ANALYSIS_ROUTINE_URL"], token: ENV["WORKOUT_ANALYSIS_ROUTINE_TOKEN"])
    @url = url
    @token = token
  end

  # @return [Boolean] True if the URL and the token are both available.
  def configured?
    @url.present? && @token.present?
  end

  # Starts one run of the routine.
  # @param activity_id [String] The Intervals.icu activity id.
  # @raise [RuntimeError] If there is no configuration.
  # @raise [ApplicationService::HttpError] If the response is not a 2xx.
  def fire!(activity_id)
    raise "The workout analysis routine is not configured" unless configured?

    headers = {
      "Authorization" => "Bearer #{@token}",
      "anthropic-version" => API_VERSION,
      "anthropic-beta" => BETA,
      "Content-Type" => "application/json"
    }

    post_json!(@url, headers: headers, body: { text: "Analyze Intervals.icu activity #{activity_id}." }.to_json, timeout: TIMEOUT)
  end
end
