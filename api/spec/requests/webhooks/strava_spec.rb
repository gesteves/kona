require "rails_helper"

RSpec.describe "Strava webhook", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  before do
    stub_env("STRAVA_WEBHOOK_VERIFY_TOKEN" => "the-verify-token")
    $redis.set(Strava::SUBSCRIPTION_KEY, "77")
    StravaCredentials.store_athlete(
      athlete_id: 42, athlete_name: "Athlete",
      access_token: "an-access-token", refresh_token: "a-refresh-token", expires_at: 6.hours.from_now.to_i
    )
  end

  def event(**overrides)
    { object_type: "activity", object_id: 123, aspect_type: "create", owner_id: 42,
      subscription_id: 77, event_time: 1_760_000_000, updates: {} }.merge(overrides)
  end

  def post_event(body)
    post "/webhooks/strava", params: body.to_json, headers: { "Content-Type" => "application/json" }
  end

  describe "GET /webhooks/strava" do
    it "echoes the challenge for our verify token" do
      get "/webhooks/strava", params: { "hub.mode" => "subscribe", "hub.challenge" => "abc", "hub.verify_token" => "the-verify-token" }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("hub.challenge" => "abc")
    end

    it "refuses another verify token" do
      get "/webhooks/strava", params: { "hub.mode" => "subscribe", "hub.challenge" => "abc", "hub.verify_token" => "nope" }

      expect(response).to have_http_status(:forbidden)
    end

    it "refuses every token when none is configured" do
      stub_env("STRAVA_WEBHOOK_VERIFY_TOKEN" => nil)

      get "/webhooks/strava", params: { "hub.mode" => "subscribe", "hub.challenge" => "abc", "hub.verify_token" => "" }

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe "POST /webhooks/strava" do
    # Strava sends the event before Intervals.icu has the activity.
    it "adds the job for a new activity, 30 seconds later" do
      post_event(event)

      expect(response).to have_http_status(:ok)
      expect(StravaActivityJob).to have_enqueued_sidekiq_job("123", 1_760_000_000).in(30.seconds)
    end

    # Strava does not sign an event, thus a sender can repeat one or forge many.
    it "adds one job only for a repeated event" do
      2.times { post_event(event) }

      expect(response).to have_http_status(:ok)
      expect(StravaActivityJob.jobs.size).to eq(1)
    end

    it "adds no job above the limit of the hour, and still answers 200" do
      stub_const("Webhooks::StravaController::MAX_NEW_PER_HOUR", 2)

      freeze_time { (1..3).each { |id| post_event(event(object_id: id)) } }

      expect(response).to have_http_status(:ok)
      expect(StravaActivityJob.jobs.map { |job| job["args"].first }).to eq(%w[1 2])
    end

    it "deletes the cached totals at each activity event" do
      %w[create update delete].each do |aspect|
        $redis.set(Strava.stats_key(42), "{}")

        post_event(event(aspect_type: aspect))

        expect($redis.exists?(Strava.stats_key(42))).to be(false), aspect
      end
    end

    it "keeps the cached totals for an athlete event" do
      $redis.set(Strava.stats_key(42), "{}")

      post_event(event(object_type: "athlete", object_id: 42, aspect_type: "update", updates: { authorized: "false" }))

      expect($redis.get(Strava.stats_key(42))).to eq("{}")
    end

    it "keeps the cached totals for an event that is not ours" do
      $redis.set(Strava.stats_key(42), "{}")

      post_event(event(subscription_id: 1))

      expect($redis.get(Strava.stats_key(42))).to eq("{}")
    end

    # ⚠️ Our own PUT to Strava makes an update event, thus a job that writes to Strava would loop.
    it "adds only the copy to Intervals.icu for an update" do
      post_event(event(aspect_type: "update", updates: { title: "New name" }))

      expect(response).to have_http_status(:ok)
      expect(IntervalsActivityJob).to have_enqueued_sidekiq_job("123").in(30.seconds)
      expect(StravaActivityJob.jobs).to be_empty
    end

    it "adds a job for each update of one activity, up to the limit of the hour" do
      stub_const("Webhooks::StravaController::MAX_UPDATED_PER_HOUR", 2)

      freeze_time { 3.times { post_event(event(aspect_type: "update")) } }

      expect(response).to have_http_status(:ok)
      expect(IntervalsActivityJob.jobs.size).to eq(2)
    end

    it "adds no copy job for a new or a deleted activity, or for an athlete event" do
      post_event(event)
      post_event(event(aspect_type: "delete"))
      post_event(event(object_type: "athlete", object_id: 42, aspect_type: "update"))

      expect(IntervalsActivityJob.jobs).to be_empty
    end

    # ⚠️ Strava does not sign an event, thus a forged deauthorization must not remove the connection.
    it "ignores a deauthorization and keeps the connection" do
      post_event(event(object_type: "athlete", object_id: 42, aspect_type: "update", updates: { authorized: "false" }))

      expect(response).to have_http_status(:ok)
      expect(StravaCredentials.connected?).to be(true)
    end

    it "refuses an event of another athlete or another subscription" do
      post_event(event(owner_id: 99))
      expect(response).to have_http_status(:forbidden)

      post_event(event(subscription_id: 1))
      expect(response).to have_http_status(:forbidden)

      expect(StravaActivityJob.jobs).to be_empty
    end

    # Strava uses 64-bit ids for activities and athletes. These values are above 2^53, thus a
    # conversion to a Float would change them.
    it "keeps each digit of a 64-bit activity id and athlete id" do
      StravaCredentials.store_athlete(
        athlete_id: 9_007_199_254_740_995, athlete_name: "Athlete",
        access_token: "an-access-token", refresh_token: "a-refresh-token", expires_at: 6.hours.from_now.to_i
      )

      post_event(event(object_id: 9_007_199_254_740_993, owner_id: 9_007_199_254_740_995))

      expect(response).to have_http_status(:ok)
      expect(StravaActivityJob).to have_enqueued_sidekiq_job("9007199254740993", 1_760_000_000)
    end

    it "refuses each event before `rake strava:subscribe` stores the subscription" do
      $redis.del(Strava::SUBSCRIPTION_KEY)

      post_event(event)

      expect(response).to have_http_status(:forbidden)
    end

    it "refuses a body with the wrong shape" do
      post_event(event(object_id: "123"))
      expect(response).to have_http_status(:bad_request)

      post "/webhooks/strava", params: "not json", headers: { "Content-Type" => "application/json" }
      expect(response).to have_http_status(:bad_request)
    end
  end
end
