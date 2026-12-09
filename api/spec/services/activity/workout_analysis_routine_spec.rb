require "rails_helper"

RSpec.describe WorkoutAnalysisRoutine do
  subject(:service) { described_class.new(url: url, token: "routine-token") }

  let(:url) { "https://api.anthropic.test/v1/claude_code/routines/trig_test/fire" }

  it "posts the Intervals.icu id to the fire URL with the routine headers" do
    stub_http_post({ id: "run-1" }.to_json)

    service.fire!("i42")

    expect(HTTParty).to have_received(:post).with(
      url,
      hash_including(
        headers: hash_including(
          "Authorization" => "Bearer routine-token",
          "anthropic-version" => described_class::API_VERSION,
          "anthropic-beta" => described_class::BETA,
          "Content-Type" => "application/json"
        ),
        body: { text: "Analyze Intervals.icu activity i42." }.to_json,
        timeout: described_class::TIMEOUT
      )
    )
  end

  it "raises on a non-2xx response, thus the job retries" do
    stub_http_post({ error: "overloaded" }.to_json, success: false, code: 529)
    expect { service.fire!("i42") }.to raise_error(ApplicationService::HttpError)
  end

  it "is configured only with both the URL and the token" do
    expect(service).to be_configured
    expect(described_class.new(url: url, token: nil)).not_to be_configured
    expect(described_class.new(url: nil, token: "routine-token")).not_to be_configured
  end

  it "raises when it is not configured" do
    expect { described_class.new(url: nil, token: nil).fire!("i42") }.to raise_error(/not configured/)
  end
end
