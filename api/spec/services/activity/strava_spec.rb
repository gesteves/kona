require "rails_helper"

RSpec.describe Strava do
  let(:redirect_uri) { "https://admin.example.test/connected-apps/strava/callback" }

  before do
    stub_env("STRAVA_CLIENT_ID" => "client-id", "STRAVA_CLIENT_SECRET" => "client-secret")
  end

  def connect!(expires_at: 6.hours.from_now)
    StravaCredentials.store_athlete(
      athlete_id: 42, athlete_name: "Athlete",
      access_token: "an-access-token", refresh_token: "a-refresh-token", expires_at: expires_at.to_i
    )
  end

  describe ".granted_scopes?" do
    it "is true only when each scope came back" do
      expect(described_class.granted_scopes?("read,activity:read_all,activity:write,profile:write")).to be(true)
      expect(described_class.granted_scopes?("read,activity:read_all,activity:write")).to be(false)
      expect(described_class.granted_scopes?("read,activity:write,profile:write")).to be(false)
      expect(described_class.granted_scopes?(nil)).to be(false)
    end
  end

  describe "#authorization_url" do
    it "asks for each scope, with the state and the callback of the request" do
      url = described_class.new.authorization_url("the-state", redirect_uri: redirect_uri)
      query = Rack::Utils.parse_query(URI(url).query)

      expect(url).to start_with(Strava::AUTHORIZE_URL)
      expect(query).to include("client_id" => "client-id", "redirect_uri" => redirect_uri,
                               "scope" => "activity:read_all,activity:write,profile:write", "state" => "the-state")
    end

    it "gives nil without the app credentials" do
      stub_env("STRAVA_CLIENT_ID" => nil)

      expect(described_class.new.authorization_url("the-state", redirect_uri: redirect_uri)).to be_nil
    end
  end

  describe "#connect!" do
    let(:token) do
      { access_token: "an-access-token", refresh_token: "a-refresh-token", expires_at: 6.hours.from_now.to_i,
        athlete: { id: 42, firstname: "Jane", lastname: "Doe" } }
    end

    it "stores the tokens and the athlete" do
      allow(HTTParty).to receive(:post).and_return(http_response(token))

      expect(described_class.new.connect!("a-code")).to be(true)

      credentials = StravaCredentials.fetch
      expect(credentials.access_token).to eq("an-access-token")
      expect(credentials.refresh_token).to eq("a-refresh-token")
      expect(credentials.athlete_name).to eq("Jane Doe")
      expect(HTTParty).to have_received(:post).with(
        Strava::TOKEN_URL,
        hash_including(body: hash_including(code: "a-code", grant_type: "authorization_code"),
                       timeout: Strava::REQUEST_TIMEOUT)
      )
    end

    it "stores nothing when Strava gives no refresh token" do
      allow(HTTParty).to receive(:post).and_return(http_response(token.except(:refresh_token)))

      expect(described_class.new.connect!("a-code")).to be(false)
      expect(StravaCredentials.connected?).to be(false)
    end

    it "stores nothing when the exchange fails" do
      allow(ErrorReporter).to receive(:report_upstream)
      allow(HTTParty).to receive(:post).and_return(http_response({ message: "Bad Request" }, success: false, code: 400))

      expect(described_class.new.connect!("a-code")).to be(false)
      expect(StravaCredentials.connected?).to be(false)
    end
  end

  describe "#update_activity!" do
    it "PUTs the fields with the stored token" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({ id: 1 }))

      described_class.new.update_activity!("123", name: "Morning Ride", description: "⚡️ Avg 200 W")

      expect(HTTParty).to have_received(:put).with(
        "#{Strava::API_URL}/activities/123",
        hash_including(body: { name: "Morning Ride", description: "⚡️ Avg 200 W" }.to_json,
                       headers: hash_including("Authorization" => "Bearer an-access-token"))
      )
    end

    it "raises on a failure, thus the job does the work again" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({}, success: false, code: 500))

      expect { described_class.new.update_activity!("123", description: "x") }.to raise_error(ApplicationService::HttpError)
    end

    it "raises with no connected athlete" do
      expect { described_class.new.update_activity!("123", description: "x") }.to raise_error(/No Strava access token/)
    end
  end

  describe "#update_athlete_ftp!" do
    it "PUTs the FTP with the stored token" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({ id: 42, ftp: nil }))

      described_class.new.update_athlete_ftp!(265)

      expect(HTTParty).to have_received(:put).with(
        "#{Strava::API_URL}/athlete",
        hash_including(body: { ftp: 265 }, headers: hash_including("Authorization" => "Bearer an-access-token"))
      )
    end

    it "raises on a failure, thus the job does the work again" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({}, success: false, code: 500))

      expect { described_class.new.update_athlete_ftp!(265) }.to raise_error(ApplicationService::HttpError)
    end
  end

  describe "#update_athlete_weight!" do
    it "PUTs the weight with the stored token" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({ id: 42 }))

      described_class.new.update_athlete_weight!(72.4)

      expect(HTTParty).to have_received(:put).with(
        "#{Strava::API_URL}/athlete",
        hash_including(body: { weight: 72.4 }, headers: hash_including("Authorization" => "Bearer an-access-token"))
      )
    end

    it "raises on a failure, thus the job does the work again" do
      connect!
      allow(HTTParty).to receive(:put).and_return(http_response({}, success: false, code: 500))

      expect { described_class.new.update_athlete_weight!(72.4) }.to raise_error(ApplicationService::HttpError)
    end
  end

  describe "#activity" do
    it "gives the name, the description, and the local start only" do
      connect!
      allow(HTTParty).to receive(:get).and_return(http_response({ name: "Ride", description: "Hello", start_date_local: "2026-07-09T06:30:00Z", distance: 1000 }))

      expect(described_class.new.activity("123")).to eq(name: "Ride", description: "Hello", start_date_local: "2026-07-09T06:30:00Z")
    end
  end

  describe "the token refresh" do
    let(:refreshed) { { access_token: "a-new-token", refresh_token: "a-new-refresh-token", expires_at: 6.hours.from_now.to_i } }

    before { allow(HTTParty).to receive(:get).and_return(http_response({ name: "Ride", description: nil })) }

    it "refreshes an access token that is about to expire, and stores BOTH new tokens" do
      connect!(expires_at: 1.minute.from_now)
      allow(HTTParty).to receive(:post).and_return(http_response(refreshed))

      described_class.new.activity("123")

      credentials = StravaCredentials.fetch
      expect(credentials.access_token).to eq("a-new-token")
      expect(credentials.refresh_token).to eq("a-new-refresh-token")
      expect(HTTParty).to have_received(:post).with(
        Strava::TOKEN_URL, hash_including(body: hash_including(grant_type: "refresh_token", refresh_token: "a-refresh-token"))
      )
      expect(HTTParty).to have_received(:get).with(anything, hash_including(headers: { "Authorization" => "Bearer a-new-token" }))
    end

    it "makes no refresh for a token that is still good" do
      connect!
      allow(HTTParty).to receive(:post)

      described_class.new.activity("123")

      expect(HTTParty).not_to have_received(:post)
    end

    it "records a refused refresh, thus the card says so" do
      connect!(expires_at: 1.minute.ago)
      allow(ErrorReporter).to receive(:report_upstream)
      allow(HTTParty).to receive(:post).and_return(http_response({ message: "Bad Request" }, success: false, code: 400))

      expect { described_class.new.activity("123") }.to raise_error(/No Strava access token/)
      expect(StravaCredentials.fetch.refresh_error).to include(code: 400)
    end

    it "waits for the token of a refresh in progress, and does not POST a second refresh" do
      connect!(expires_at: 1.minute.ago)
      $redis.set(Strava::REFRESH_LOCK_KEY, "1")
      allow(HTTParty).to receive(:post)
      service = described_class.new
      allow(service).to receive(:sleep) { StravaCredentials.store_tokens(**refreshed) }

      service.activity("123")

      expect(HTTParty).not_to have_received(:post)
      expect(HTTParty).to have_received(:get).with(anything, hash_including(headers: { "Authorization" => "Bearer a-new-token" }))
    end
  end

  describe "#subscribe!" do
    let(:callback_url) { "https://api.example.test/webhooks/strava" }

    before { stub_env("STRAVA_WEBHOOK_VERIFY_TOKEN" => "the-verify-token") }

    it "makes the subscription and stores its id" do
      allow(HTTParty).to receive(:get).and_return(http_response([]))
      allow(HTTParty).to receive(:post).and_return(http_response({ id: 77 }))

      expect(described_class.new.subscribe!(callback_url)).to eq("77")
      expect(described_class.subscription_id).to eq("77")
      expect(HTTParty).to have_received(:post).with(
        "#{Strava::API_URL}/push_subscriptions",
        hash_including(body: hash_including(callback_url: callback_url, verify_token: "the-verify-token"))
      )
    end

    # ⚠️ Strava permits one subscription for each app. After a Redis flush, the task must find it.
    it "stores the id of the subscription that exists, and makes no second one" do
      allow(HTTParty).to receive(:get).and_return(http_response([ { id: 77, callback_url: callback_url } ]))
      allow(HTTParty).to receive(:post)

      expect(described_class.new.subscribe!(callback_url)).to eq("77")
      expect(HTTParty).not_to have_received(:post)
    end

    it "refuses to replace a subscription for another URL" do
      allow(HTTParty).to receive(:get).and_return(http_response([ { id: 77, callback_url: "https://old.example.test/hook" } ]))

      expect { described_class.new.subscribe!(callback_url) }.to raise_error(/already uses/)
      expect(described_class.subscription_id).to be_nil
    end
  end

  describe "#disconnect!" do
    it "revokes the access and clears the store" do
      connect!
      allow(HTTParty).to receive(:post).and_return(http_response({}))

      described_class.new.disconnect!

      expect(HTTParty).to have_received(:post).with(Strava::DEAUTHORIZE_URL, hash_including(body: { access_token: "an-access-token" }))
      expect(StravaCredentials.connected?).to be(false)
    end

    it "clears the store when Strava is away" do
      connect!
      allow(ErrorReporter).to receive(:report_upstream)
      allow(HTTParty).to receive(:post).and_raise(Net::OpenTimeout)

      described_class.new.disconnect!

      expect(StravaCredentials.connected?).to be(false)
    end
  end

  describe "#profile_url" do
    it "links to the profile of the connected athlete" do
      connect!

      expect(described_class.new.profile_url).to eq("https://www.strava.com/athletes/42")
    end

    it "gives nil with no athlete" do
      expect(described_class.new.profile_url).to be_nil
    end
  end

  describe "#stats" do
    include ActiveSupport::Testing::TimeHelpers

    let(:activities) do
      [
        { sport_type: "Swim",             distance: 1000 },
        { sport_type: "Ride",             distance: 20000 },
        { sport_type: "VirtualRide",      distance: 10000 },
        { sport_type: "GravelRide",       distance: 5000 },
        { sport_type: "MountainBikeRide", distance: 3000 },
        { sport_type: "EBikeRide",        distance: 40000 }, # not cycling
        { sport_type: "Run",              distance: 5000 },
        { sport_type: "TrailRun",         distance: 8000 },
        { sport_type: "VirtualRun" },
        { sport_type: "Walk",             distance: 3000 }   # not counted
      ]
    end

    before do
      connect!
      allow_any_instance_of(Location).to receive(:time_zone).and_return("America/Denver")
    end

    it "sums the distances by sport type, and counts only swims, rides, and runs" do
      allow(HTTParty).to receive(:get).and_return(http_response(activities))

      expect(described_class.new.stats).to eq(
        swim_distance: 1000, bike_distance: 38000, run_distance: 13000, total_activities: 8
      )
    end

    it "asks for the last month in the local zone, with the access token" do
      allow(HTTParty).to receive(:get).and_return(http_response([]))

      travel_to Time.utc(2026, 12, 3, 3, 0) do # still Dec 2 in Denver
        connect!
        described_class.new.stats
      end

      zone = ActiveSupport::TimeZone["America/Denver"]
      expect(HTTParty).to have_received(:get).with(
        "#{Strava::API_URL}/athlete/activities",
        hash_including(
          query: { after: zone.local(2026, 11, 2).to_i, before: zone.local(2026, 12, 2).end_of_day.to_i,
                   page: 1, per_page: Strava::ACTIVITIES_PER_PAGE },
          headers: { "Authorization" => "Bearer an-access-token" },
          timeout: Strava::REQUEST_TIMEOUT
        )
      )
    end

    it "gets the next page while a page is full" do
      full_page = Array.new(Strava::ACTIVITIES_PER_PAGE) { { sport_type: "Run", distance: 1 } }
      allow(HTTParty).to receive(:get).and_return(http_response(full_page), http_response([ { sport_type: "Swim", distance: 50 } ]))

      stats = described_class.new.stats

      expect(stats).to include(run_distance: Strava::ACTIVITIES_PER_PAGE, swim_distance: 50,
                               total_activities: Strava::ACTIVITIES_PER_PAGE + 1)
      expect(HTTParty).to have_received(:get).twice
      expect(HTTParty).to have_received(:get).with(anything, hash_including(query: hash_including(page: 2)))
    end

    it "caches the totals until the next local midnight" do
      allow(HTTParty).to receive(:get).and_return(http_response(activities))

      travel_to Time.utc(2026, 12, 3, 3, 0) do # 20:00 on Dec 2 in Denver
        connect!
        described_class.new.stats
        described_class.new.stats

        expect(HTTParty).to have_received(:get).once
        expect($redis.ttl("strava:stats:42")).to eq(4.hours.to_i)
      end
    end

    it "clamps the start of the window to the end of a short month" do
      allow(HTTParty).to receive(:get).and_return(http_response([]))

      travel_to Time.utc(2026, 3, 31, 18, 0) do
        connect!
        described_class.new.stats
      end

      zone = ActiveSupport::TimeZone["America/Denver"]
      expect(HTTParty).to have_received(:get).with(
        anything, hash_including(query: hash_including(after: zone.local(2026, 2, 28).to_i))
      )
    end

    it "gets the totals again after expire_stats" do
      allow(HTTParty).to receive(:get).and_return(http_response(activities))

      described_class.new.stats
      described_class.expire_stats(42)
      described_class.new.stats

      expect(HTTParty).to have_received(:get).twice
    end

    it "gives nil when a page fails, and keeps that failure for 15 minutes" do
      allow(HTTParty).to receive(:get).and_return(http_response({ message: "Rate Limit Exceeded" }, success: false, code: 429))

      expect(described_class.new.stats).to be_nil
      expect($redis.get("strava:stats:42")).to eq(ApplicationService::EMPTY_SENTINEL)
      expect($redis.ttl("strava:stats:42")).to eq(15.minutes.to_i)
    end

    # ⚠️ A timeout raises, and a 429 does not. Both must stop the next page from the same slow call.
    it "keeps a timeout for 15 minutes too" do
      allow(HTTParty).to receive(:get).and_raise(Net::ReadTimeout)
      allow(ErrorReporter).to receive(:report_upstream)

      expect(described_class.new.stats).to be_nil
      expect($redis.ttl("strava:stats:42")).to eq(15.minutes.to_i)
    end

    it "gives nil when the token refresh fails, with no call for the activities" do
      StravaCredentials.store_tokens(access_token: "old", refresh_token: "a-refresh-token", expires_at: 1.minute.ago.to_i)
      allow(ErrorReporter).to receive(:report_upstream)
      allow(HTTParty).to receive(:post).and_return(http_response({ message: "Bad Request" }, success: false, code: 400))
      allow(HTTParty).to receive(:get)

      expect(described_class.new.stats).to be_nil
      expect(HTTParty).not_to have_received(:get)
    end

    it "gives nil with no connected athlete, and makes no call" do
      StravaCredentials.clear
      allow(HTTParty).to receive(:get)

      expect(described_class.new.stats).to be_nil
      expect(HTTParty).not_to have_received(:get)
    end
  end
end
