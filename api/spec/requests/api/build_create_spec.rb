require "rails_helper"

RSpec.describe "Build", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:token) { "test-token" }

  before do
    stub_env("API_TOKEN" => token)
  end

  it "rejects requests without a bearer token" do
    post "/api/build"
    expect(response).to have_http_status(:unauthorized)
  end

  it "rejects requests with the wrong bearer token" do
    post "/api/build", headers: { "Authorization" => "Bearer nope" }
    expect(response).to have_http_status(:unauthorized)
  end

  it "enqueues a SiteBuildJob with the manual event type" do
    allow($redis).to receive(:set).and_return(true)

    post "/api/build", headers: { "Authorization" => "Bearer #{token}" }

    expect(response).to have_http_status(:accepted)
    expect(SiteBuildJob).to have_enqueued_sidekiq_job("api-build")
  end

  it "takes a short lock so repeats inside the window don't queue another build" do
    expect($redis).to receive(:set).with("build:trigger_lock", "1", nx: true, ex: 60).and_return(true)

    post "/api/build", headers: { "Authorization" => "Bearer #{token}" }

    expect(response).to have_http_status(:accepted)
  end

  it "returns 429 without enqueueing when the lock is already held" do
    allow($redis).to receive(:set).and_return(false)

    post "/api/build", headers: { "Authorization" => "Bearer #{token}" }

    expect(response).to have_http_status(:too_many_requests)
    expect(SiteBuildJob.jobs).to be_empty
  end

  describe "POST /api/build/published" do
    it "rejects requests without a bearer token, and records nothing" do
      post "/api/build/published"

      expect(response).to have_http_status(:unauthorized)
      expect(SiteBuildJob.published_at).to be_nil
    end

    it "records the time of the deploy, and starts no build" do
      freeze_time do
        post "/api/build/published", headers: { "Authorization" => "Bearer #{token}" }

        expect(response).to have_http_status(:no_content)
        expect(SiteBuildJob.published_at).to eq(Time.now.utc.floor)
      end
      expect(SiteBuildJob.jobs).to be_empty
    end
  end
end
