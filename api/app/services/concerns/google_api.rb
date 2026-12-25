# The shared code of the services on the Google Maps platform: Maps, Pollen, and Air Quality. They
# all use one API key, and this file reads it in one place.
module GoogleApi
  private

  def google_api_key
    ENV["GOOGLE_API_KEY"]
  end

  # Reports a refusal of a Maps web service. ⚠️ Those services answer a bad key or a quota with a
  # 200 and a `status` in the body, thus `parse_json` counts the answer as a success.
  # @param data [Hash, nil] The parsed answer.
  # @param url [String] The URL of the request.
  # @return [Hash, nil] The same answer.
  def report_google_refusal(data, url)
    status = data&.dig(:status)
    if status.present? && !%w[OK ZERO_RESULTS].include?(status)
      Rails.logger.error("#{self.class.name}: Google answered #{status}")
      report_upstream_error("Google answered #{status}", status: status, url: url)
    end
    data
  end
end
