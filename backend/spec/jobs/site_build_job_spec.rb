require "rails_helper"

RSpec.describe SiteBuildJob do
  let(:success) { instance_double(HTTParty::Response, success?: true, code: 204) }

  before do
    stub_env("GITHUB_DISPATCH_TOKEN" => "ghp_test", "GITHUB_REPOSITORY" => "owner/kona")
  end

  it "POSTs a repository_dispatch event to the configured repo with the auth + api headers" do
    expect(HTTParty).to receive(:post).with(
      "https://api.github.com/repos/owner/kona/dispatches",
      hash_including(
        headers: hash_including(
          "Authorization" => "Bearer ghp_test",
          "Accept" => "application/vnd.github+json",
          "X-GitHub-Api-Version" => "2022-11-28",
          "User-Agent" => "kona-api"
        ),
        body: { event_type: "contentful-publish" }.to_json
      )
    ).and_return(success)

    described_class.new.perform
  end

  it "dispatches the event type it's given (the /api/build caller's)" do
    expect(HTTParty).to receive(:post).with(
      "https://api.github.com/repos/owner/kona/dispatches",
      hash_including(body: { event_type: "api-build" }.to_json)
    ).and_return(success)

    described_class.new.perform("api-build")
  end

  it "dispatches the event type it's given (the admin Republish caller's)" do
    expect(HTTParty).to receive(:post).with(
      "https://api.github.com/repos/owner/kona/dispatches",
      hash_including(body: { event_type: "admin-republish" }.to_json)
    ).and_return(success)

    described_class.new.perform(described_class::ADMIN_EVENT_TYPE)
  end

  it "raises on a non-2xx response so Sidekiq retries" do
    allow(HTTParty).to receive(:post).and_return(instance_double(HTTParty::Response, success?: false, code: 403))
    expect { described_class.new.perform }.to raise_error(RuntimeError, /repository_dispatch failed \(HTTP 403\)/)
  end

  # An expired token, or one that cannot reach the repo, must not retry for 24 hours.
  [ 401, 404, 422 ].each do |code|
    it "fails permanently on a #{code}" do
      allow(HTTParty).to receive(:post).and_return(instance_double(HTTParty::Response, success?: false, code: code))
      expect { described_class.new.perform }.to raise_error(PermanentError, /HTTP #{code}/)
    end
  end

  it "is a no-op (no HTTP call) when GITHUB_DISPATCH_TOKEN is unset" do
    stub_env("GITHUB_DISPATCH_TOKEN" => nil)
    expect(HTTParty).not_to receive(:post)
    described_class.new.perform
  end

  it "is a no-op (no HTTP call) when GITHUB_REPOSITORY is unset" do
    stub_env("GITHUB_REPOSITORY" => nil)
    expect(HTTParty).not_to receive(:post)
    described_class.new.perform
  end

  describe ".claim_trigger_lock" do
    it "takes the shared build-now lock with a 60-second expiry" do
      expect($redis).to receive(:set).with("build:trigger_lock", "1", nx: true, ex: 60).and_return(true)

      expect(described_class.claim_trigger_lock).to be(true)
    end

    it "is false while another caller holds the lock" do
      allow($redis).to receive(:set).and_return(false)

      expect(described_class.claim_trigger_lock).to be(false)
    end
  end

  describe ".coalesce_asset_build" do
    it "schedules one build and opens a 60-second window" do
      allow(described_class).to receive(:perform_in)

      expect(described_class.coalesce_asset_build).to be(true)
      expect(described_class).to have_received(:perform_in)
        .with(described_class::ASSET_WINDOW, described_class::CONTENTFUL_EVENT_TYPE)
      expect($redis.ttl(described_class::ASSET_WINDOW_KEY)).to be_between(1, 60)
    end

    it "schedules nothing while the window is open" do
      allow(described_class).to receive(:perform_in)
      described_class.coalesce_asset_build

      expect(described_class.coalesce_asset_build).to be(false)
      expect(described_class).to have_received(:perform_in).once
    end

    # ⚠️ The window is its own key. The trigger lock makes a publish go away with no message, and
    # the scheduled jid belongs to the Republish form of the admin. An asset publish must touch
    # neither one.
    it "touches neither the trigger lock nor the scheduled republish" do
      allow(described_class).to receive(:perform_in)
      described_class.coalesce_asset_build

      expect($redis.exists?(described_class::TRIGGER_LOCK_KEY)).to be(false)
      expect($redis.exists?(described_class::SCHEDULED_JID_KEY)).to be(false)
    end
  end

  describe "the scheduled republish" do
    let(:scheduled_set) { instance_double(Sidekiq::ScheduledSet) }
    let(:scheduled_job) { instance_double(Sidekiq::SortedEntry) }

    before do
      allow(Sidekiq::ScheduledSet).to receive(:new).and_return(scheduled_set)
      allow($redis).to receive(:getdel).with("build:scheduled_jid").and_return(nil)
      allow($redis).to receive(:set)
    end

    it "keeps the jid, with a TTL that outlives the job" do
      allow(described_class).to receive(:perform_in).and_return("abc123")
      expect($redis).to receive(:set).with("build:scheduled_jid", "abc123", ex: 10.minutes.to_i + 60)

      described_class.schedule_in(10.minutes, described_class::ADMIN_EVENT_TYPE)
    end

    # ⚠️ A scheduled job with no jid in the key is one that cancel_scheduled can never find.
    it "removes the job that it scheduled when it cannot keep the jid, and raises" do
      allow(described_class).to receive(:perform_in).and_return("abc123")
      allow($redis).to receive(:set).and_raise(RedisClient::CannotConnectError)
      allow(scheduled_set).to receive(:find_job).with("abc123").and_return(scheduled_job)
      allow(scheduled_job).to receive(:delete)

      expect { described_class.schedule_in(10.minutes, described_class::ADMIN_EVENT_TYPE) }.to raise_error(RedisClient::CannotConnectError)
      expect(scheduled_job).to have_received(:delete)
    end

    it "cancels the build that is scheduled before it schedules the next one" do
      allow($redis).to receive(:getdel).with("build:scheduled_jid").and_return("old-jid")
      allow(scheduled_set).to receive(:find_job).with("old-jid").and_return(scheduled_job)
      expect(scheduled_job).to receive(:delete).and_return(true)

      expect(described_class.schedule_in(5.minutes, described_class::ADMIN_EVENT_TYPE)).to be(true)
      expect(described_class).to have_enqueued_sidekiq_job("admin-republish").at(5.minutes.from_now)
    end

    it "says that it cancelled nothing when no build is scheduled" do
      expect(described_class.cancel_scheduled).to be(false)
    end

    # ⚠️ The jid can name a job that ran already, or one that a person deleted in /sidekiq.
    it "says that it cancelled nothing when the jid is no longer in the scheduled set" do
      allow($redis).to receive(:getdel).with("build:scheduled_jid").and_return("gone")
      allow(scheduled_set).to receive(:find_job).with("gone").and_return(nil)

      expect(described_class.cancel_scheduled).to be(false)
    end
  end

  describe ".published_at" do
    it "is nil when no deploy reported a time" do
      expect(described_class.published_at).to be_nil
    end

    it "is nil for a value that is not a time" do
      $redis.set(described_class::PUBLISHED_AT_KEY, "yesterday")

      expect(described_class.published_at).to be_nil
    end
  end

  describe ".scheduled_at" do
    let(:scheduled_set) { instance_double(Sidekiq::ScheduledSet) }

    before { allow(Sidekiq::ScheduledSet).to receive(:new).and_return(scheduled_set) }

    # ⚠️ The nav calls this on each admin page, thus the usual case must not read the full set.
    it "is nil when no republish is scheduled, and never reads the set" do
      expect(described_class.scheduled_at).to be_nil
      expect(Sidekiq::ScheduledSet).not_to have_received(:new)
    end

    it "is the time of the job" do
      $redis.set(described_class::SCHEDULED_JID_KEY, "abc123")
      time = Time.utc(2026, 12, 31, 20, 52)
      allow(scheduled_set).to receive(:find_job).with("abc123").and_return(instance_double(Sidekiq::SortedEntry, at: time))

      expect(described_class.scheduled_at).to eq(time)
    end

    it "is nil when the job is no longer in the scheduled set" do
      $redis.set(described_class::SCHEDULED_JID_KEY, "gone")
      allow(scheduled_set).to receive(:find_job).with("gone").and_return(nil)

      expect(described_class.scheduled_at).to be_nil
    end
  end

  it "retries failed jobs for up to 24 hours" do
    expect(described_class.get_sidekiq_options["retry_for"]).to eq(24.hours)
  end
end
