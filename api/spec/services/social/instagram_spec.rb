require "rails_helper"

# The connection and the token refresh are in MetaAccount, and threads_spec.rb covers their rules.
RSpec.describe Instagram do
  let(:service) { described_class.new }
  let(:image_url) { "https://api.example.test/api/social-photos/1/2" }

  before { stub_env("INSTAGRAM_APP_ID" => "app-id", "INSTAGRAM_APP_SECRET" => "app-secret") }

  def connect!
    InstagramCredentials.store_account(access_token: "a-token", expires_in: 60.days.to_i, user_id: "17841", username: "me")
  end

  it "asks for the permissions that a story and its comment need" do
    url = service.authorization_url("a-state", redirect_uri: "https://admin.example.test/callback")

    expect(url).to start_with("https://www.instagram.com/oauth/authorize?client_id=app-id")
    expect(url).to include("scope=instagram_business_basic%2Cinstagram_business_content_publish%2Cinstagram_business_manage_comments", "state=a-state")
  end

  # ⚠️ Instagram names the id for a post `user_id`, and Threads names it `id`.
  it "stores the 60-day token and the id for a post" do
    allow(HTTParty).to receive(:post).with("https://api.instagram.com/oauth/access_token", anything)
                                     .and_return(http_response({ access_token: "short", user_id: 1 }))
    allow(HTTParty).to receive(:get).with("https://graph.instagram.com/access_token", hash_including(query: hash_including(grant_type: "ig_exchange_token", access_token: "short")))
                                    .and_return(http_response({ access_token: "long", expires_in: 60.days.to_i }))
    allow(HTTParty).to receive(:get).with("#{described_class::API_URL}/me", hash_including(query: { fields: "user_id,username", access_token: "long" }))
                                    .and_return(http_response({ id: "1", user_id: "17841", username: "me" }))

    expect(service.connect!("a-code", redirect_uri: "https://admin.example.test/callback")).to be(true)
    expect(InstagramCredentials.fetch).to have_attributes(access_token: "long", user_id: "17841", username: "me")
    expect(ThreadsCredentials).not_to be_connected
  end

  it "refreshes the token at Instagram" do
    connect!
    $redis.hset(InstagramCredentials::REDIS_KEY, "issued_at", 2.days.ago.utc.iso8601)
    allow(HTTParty).to receive(:get).with("https://graph.instagram.com/refresh_access_token", hash_including(query: { grant_type: "ig_refresh_token", access_token: "a-token" }))
                                    .and_return(http_response({ access_token: "new", expires_in: 60.days.to_i }))

    expect(service.refresh!).to eq(:refreshed)
    expect(InstagramCredentials.fetch.access_token).to eq("new")
  end

  describe "#post_story!" do
    before { connect! }

    # Answers each call to Meta, and records it.
    # @param statuses [Array<String>] The status of the container at each read. The last one repeats.
    # @param publish [Object] The answer to the publish.
    def stub_meta(*statuses, publish: http_response({ id: "story" }))
      @calls = []
      allow(HTTParty).to receive(:post) do |url, options|
        @calls << [ url.delete_prefix("#{described_class::API_URL}/"), options[:body] ]
        next publish if url.end_with?("media_publish")

        http_response({ id: "container-#{@calls.count { |path, _| path.end_with?("/media") }}" })
      end
      allow(HTTParty).to receive(:get) do
        http_response({ status_code: statuses.many? ? statuses.shift : statuses.first, status: "the reason" })
      end
    end

    def post! = service.post_story!(image_url: image_url, idempotency_key: "key")

    def paths = @calls.map(&:first)

    it "makes a story container, waits for it, and publishes it" do
      stub_meta("IN_PROGRESS", "FINISHED")
      post!

      expect(@calls).to eq([ [ "17841/media", { media_type: "STORIES", image_url: image_url } ],
                             [ "17841/media_publish", { creation_id: "container-1" } ] ])
      expect(HTTParty).to have_received(:post).with(anything, hash_including(headers: { "Authorization" => "Bearer a-token" }, timeout: described_class::REQUEST_TIMEOUT)).twice
    end

    it "posts one story for one key, and gives its id each time" do
      stub_meta("FINISHED")

      expect(Array.new(2) { post! }).to eq(%w[story story])
      expect(paths).to eq(%w[17841/media 17841/media_publish])
    end

    it "waits for the same container in the next attempt" do
      stub_meta("IN_PROGRESS")
      expect { post! }.to raise_error(/still not ready/)
      expect(HTTParty).to have_received(:get).exactly(described_class::CONTAINER_POLL_ATTEMPTS).times

      allow(HTTParty).to receive(:get).and_return(http_response({ status_code: "FINISHED" }))
      post!
      expect(paths).to eq(%w[17841/media 17841/media_publish])
    end

    # ⚠️ Without this, a lost answer to the publish gives a second story, or an error for a day.
    it "does not publish again a container that Instagram published" do
      stub_meta("FINISHED", "PUBLISHED", publish: http_response("", success: false, code: 504))
      expect { post! }.to raise_error(/504/)
      expect(Array.new(2) { post! }).to eq([ nil, nil ])

      expect(paths).to eq(%w[17841/media 17841/media_publish])
    end

    it "makes a new container after one that failed" do
      stub_meta("ERROR", "FINISHED")
      expect { post! }.to raise_error(/could not process the story: the reason/)
      post!

      expect(@calls.last).to eq([ "17841/media_publish", { creation_id: "container-2" } ])
    end

    it "fails for good with no account, with an expired token, and with a token that Instagram refuses" do
      allow(HTTParty).to receive(:post).and_return(http_response({ error: { code: 190, message: "Invalid token" } }, success: false, code: 400))
      expect { post! }.to raise_error(PermanentError, /Invalid token/)

      $redis.hset(InstagramCredentials::REDIS_KEY, "expires_at", 1.hour.ago.utc.iso8601)
      expect { described_class.new.post_story!(image_url: image_url, idempotency_key: "key") }.to raise_error(PermanentError, /expired/)

      InstagramCredentials.clear
      expect { described_class.new.post_story!(image_url: image_url, idempotency_key: "key") }.to raise_error(PermanentError, /not connected/)
      expect(HTTParty).to have_received(:post).once
    end

    it "lets the job try again after another error, also with a body that is not JSON" do
      allow(HTTParty).to receive(:post).and_return(http_response("<html>", success: false, code: 502))

      expect { post! }.to raise_error(RuntimeError, /502/)
    end
  end

  describe "#post_comment!" do
    before { connect! }

    def comment! = service.post_comment!(story_id: "story", message: "Hi & bye", idempotency_key: "key")

    def stub_answer(...) = allow(HTTParty).to receive(:post).and_return(http_response(...))

    it "posts one comment for one key" do
      stub_answer({ id: "comment" })
      2.times { comment! }

      expect(HTTParty).to have_received(:post).once.with("#{described_class::API_URL}/story/comments", hash_including(body: { message: "Hi & bye" }))
    end

    it "lets the job try again after a refusal, and gives the error of Meta" do
      stub_answer({ error: { code: 100, message: "Unsupported" } }, success: false, code: 400)
      expect { comment! }.to raise_error(described_class::RefusedError, /Unsupported/)

      stub_answer({ id: "comment" })
      comment!
      expect(HTTParty).to have_received(:post).twice
    end

    # ⚠️ Without this, a lost answer gives two public comments.
    it "does not try again when the comment can be public already" do
      [ -> { raise Net::ReadTimeout }, -> { http_response("", success: false, code: 504) } ].each_with_index do |answer, index|
        allow(HTTParty).to receive(:post) { answer.call }
        expect { service.post_comment!(story_id: "story", message: "Hi", idempotency_key: "k#{index}") }.to raise_error(PermanentError, /public already/)
      end
    end

    it "fails for good with no account, and with a token that Instagram refuses" do
      stub_answer({ error: { code: 190, message: "Invalid token" } }, success: false, code: 400)
      expect { comment! }.to raise_error(PermanentError, /Invalid token/)

      InstagramCredentials.clear
      expect { described_class.new.post_comment!(story_id: "story", message: "Hi", idempotency_key: "key") }.to raise_error(PermanentError, /not connected/)
    end
  end
end
