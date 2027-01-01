require "rails_helper"

RSpec.describe Threads do
  # ⚠️ Meta takes ONE topic for each post, of 1 to 50 characters, and it refuses a period and an
  # ampersand. Admin::SocialController checks a draft against these before it adds the job.
  describe ".normalize_topic" do
    it "removes a leading hash and the space at each end" do
      expect(described_class.normalize_topic("  #Cycling ")).to eq("Cycling")
      expect(described_class.normalize_topic("##Cycling")).to eq("Cycling")
    end

    it "keeps the words of a topic that has more than one" do
      expect(described_class.normalize_topic("Bike Racing")).to eq("Bike Racing")
    end

    it "takes nil" do
      expect(described_class.normalize_topic(nil)).to eq("")
    end
  end

  # Meta: "Text posts are limited to 500 characters", and "emojis are counted as the number of
  # UTF-8 bytes".
  describe ".post_length" do
    it "counts each character of plain text, with an accent as one" do
      expect(described_class.post_length("Hello")).to eq(5)
      expect(described_class.post_length("café")).to eq(4)
      expect(described_class.post_length(nil)).to eq(0)
    end

    it "counts an emoji as its UTF-8 bytes" do
      expect(described_class.post_length("🙂")).to eq(4)
      expect(described_class.post_length("Go 🙂")).to eq(3 + 4)
      expect(described_class.post_length("🇺🇸")).to eq(8)
      expect(described_class.post_length("👨‍👩‍👧‍👦")).to eq("👨‍👩‍👧‍👦".bytesize)
    end
  end

  describe ".valid_topic?" do
    it "takes an ordinary topic" do
      expect(described_class.valid_topic?("Cycling")).to be(true)
      expect(described_class.valid_topic?("a" * described_class::TOPIC_MAX_CHARACTERS)).to be(true)
    end

    it "refuses an empty topic and one past the limit" do
      expect(described_class.valid_topic?("")).to be(false)
      expect(described_class.valid_topic?(nil)).to be(false)
      expect(described_class.valid_topic?("a" * (described_class::TOPIC_MAX_CHARACTERS + 1))).to be(false)
    end

    # ⚠️ The two characters that Meta names. A container that holds one is refused, and the job
    # would then retry a draft that can never work.
    it "refuses a period and an ampersand" do
      expect(described_class.valid_topic?("bikes.and.things")).to be(false)
      expect(described_class.valid_topic?("bikes & things")).to be(false)
    end
  end

  let(:redirect_uri) { "https://admin.example.test/connected-apps/threads/callback" }

  before do
    stub_env("THREADS_APP_ID" => "app-id", "THREADS_APP_SECRET" => "app-secret")
  end

  def connect!(issued_at: Time.current)
    ThreadsCredentials.store_account(
      access_token: "a-long-lived-token", expires_in: 60.days.to_i,
      user_id: "12345", username: "me"
    )
    $redis.hset(ThreadsCredentials::REDIS_KEY, "issued_at", issued_at.utc.iso8601)
  end

  describe "#configured?" do
    it "is true with both app credentials" do
      expect(described_class.new).to be_configured
    end

    it "is false without them" do
      stub_env("THREADS_APP_SECRET" => nil)

      expect(described_class.new).not_to be_configured
    end
  end

  describe "#authorization_url" do
    it "points at Threads and carries the state and the callback of the caller" do
      url = described_class.new.authorization_url("a-state", redirect_uri: redirect_uri)

      expect(url).to start_with("https://threads.net/oauth/authorize?")
      expect(url).to include("client_id=app-id")
      expect(url).to include("response_type=code")
      expect(url).to include("state=a-state")
      expect(url).to include("scope=#{CGI.escape('threads_basic,threads_content_publish')}")
      expect(url).to include(CGI.escape(redirect_uri))
    end

    it "is nil with no app credentials" do
      stub_env("THREADS_APP_ID" => nil)

      expect(described_class.new.authorization_url("a-state", redirect_uri: redirect_uri)).to be_nil
    end
  end

  describe "#connect!" do
    # The three calls of the flow: the code gives a 1-hour token, the exchange gives the 60-day
    # token, and /me gives the name.
    def stub_flow(profile: { id: "12345", username: "me" })
      allow(HTTParty).to receive(:post).and_return(http_response({ access_token: "short-lived", user_id: "12345" }))
      allow(HTTParty).to receive(:get) do |url, _options|
        if url.include?("/me")
          http_response(profile)
        else
          http_response({ access_token: "a-long-lived-token", expires_in: 60.days.to_i })
        end
      end
    end

    it "stores the long-lived token and the account" do
      stub_flow

      expect(described_class.new.connect!("a-code", redirect_uri: redirect_uri)).to be(true)

      credentials = ThreadsCredentials.fetch
      expect(credentials.access_token).to eq("a-long-lived-token")
      expect(credentials.username).to eq("me")
      expect(credentials.expires_at).to be_within(1.minute).of(60.days.from_now)
    end

    it "exchanges the code with the same redirect URI that the authorization used" do
      stub_flow

      described_class.new.connect!("a-code", redirect_uri: redirect_uri)

      expect(HTTParty).to have_received(:post).with(
        "https://graph.threads.net/oauth/access_token",
        hash_including(body: hash_including(code: "a-code", redirect_uri: redirect_uri, grant_type: "authorization_code"))
      )
    end

    # ⚠️ The callback is a request with a 20-second rack-timeout. A Meta that hangs must give the
    # message of the page and not a 500.
    it "gives each call a timeout" do
      stub_flow

      described_class.new.connect!("a-code", redirect_uri: redirect_uri)

      expect(HTTParty).to have_received(:post).with(anything, hash_including(timeout: described_class::REQUEST_TIMEOUT))
      expect(HTTParty).to have_received(:get).with(anything, hash_including(timeout: described_class::REQUEST_TIMEOUT)).twice
    end

    # ⚠️ The short-lived token lasts an hour. To store it would give a connection that dies the
    # same day.
    it "exchanges the short-lived token for the 60-day one" do
      stub_flow

      described_class.new.connect!("a-code", redirect_uri: redirect_uri)

      expect(HTTParty).to have_received(:get).with(
        "https://graph.threads.net/access_token",
        hash_including(query: hash_including(grant_type: "th_exchange_token", access_token: "short-lived"))
      )
    end

    it "stores nothing when the code is refused" do
      allow(HTTParty).to receive(:post).and_return(http_response({ error: "invalid" }, success: false, code: 400))

      expect(described_class.new.connect!("a-code", redirect_uri: redirect_uri)).to be(false)
      expect(ThreadsCredentials.connected?).to be(false)
    end

    # ⚠️ A token that cannot read its own account is not a connection.
    it "stores nothing when the token cannot read the account" do
      stub_flow(profile: { error: "unauthorized" })

      expect(described_class.new.connect!("a-code", redirect_uri: redirect_uri)).to be(false)
      expect(ThreadsCredentials.connected?).to be(false)
    end

    it "does nothing with no app credentials" do
      stub_env("THREADS_APP_ID" => nil)
      allow(HTTParty).to receive(:post)

      expect(described_class.new.connect!("a-code", redirect_uri: redirect_uri)).to be(false)
      expect(HTTParty).not_to have_received(:post)
    end
  end

  describe "#refresh!" do
    it "stores the new token and moves the expiry out" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({ access_token: "a-renewed-token", expires_in: 60.days.to_i }))

      expect(described_class.new.refresh!).to eq(:refreshed)

      credentials = ThreadsCredentials.fetch
      expect(credentials.access_token).to eq("a-renewed-token")
      expect(credentials.expires_at).to be_within(1.minute).of(60.days.from_now)
      expect(HTTParty).to have_received(:get).with(
        "https://graph.threads.net/refresh_access_token",
        hash_including(query: hash_including(grant_type: "th_refresh_token", access_token: "a-long-lived-token"))
      )
    end

    # ⚠️ Meta refuses a refresh before the token is 24 hours old. That is "not yet", and the card
    # must not say "Needs attention" for a connection that a person made minutes ago.
    it "waits, without calling Meta, while the token is too new" do
      connect!
      allow(HTTParty).to receive(:get)

      expect(described_class.new.refresh!).to eq(:too_soon)
      expect(HTTParty).not_to have_received(:get)
      expect(ThreadsCredentials.fetch.refresh_error).to be_nil
    end

    it "does nothing with no account connected" do
      allow(HTTParty).to receive(:get)

      expect(described_class.new.refresh!).to eq(:skipped)
      expect(HTTParty).not_to have_received(:get)
    end

    # ⚠️ An expired token cannot be renewed, thus a call would only record a failure. The answer
    # names the state, and it is not the same as "no account": the job writes a warning for it.
    it "answers :expired once the token expired, and calls nobody" do
      connect!(issued_at: 61.days.ago)
      $redis.hset(ThreadsCredentials::REDIS_KEY, "expires_at", 1.day.ago.utc.iso8601)
      allow(HTTParty).to receive(:get)

      expect(described_class.new.refresh!).to eq(:expired)
      expect(HTTParty).not_to have_received(:get)
    end

    it "gives Meta a timeout" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({ access_token: "a-renewed-token", expires_in: 60.days.to_i }))

      described_class.new.refresh!

      expect(HTTParty).to have_received(:get).with(anything, hash_including(timeout: described_class::REQUEST_TIMEOUT))
    end

    it "records a 4xx, so the card can say the connection needs attention" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({ error: "expired" }, success: false, code: 400))

      expect(described_class.new.refresh!).to eq(:failed)
      expect(ThreadsCredentials.fetch.refresh_error).to include(code: 400)
      expect(ThreadsCredentials.connected?).to be(true)
    end

    # ⚠️ A 5xx means Meta is away. The next run recovers, and the owner needs no message.
    it "keeps quiet about a 5xx" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({}, success: false, code: 503))

      expect(described_class.new.refresh!).to eq(:failed)
      expect(ThreadsCredentials.fetch.refresh_error).to be_nil
    end

    it "reports a 200 with no token, which the card would otherwise never show" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({ access_token: "" }))
      allow(ErrorReporter).to receive(:report_upstream)

      expect(described_class.new.refresh!).to eq(:failed)
      expect(ErrorReporter).to have_received(:report_upstream).with("Threads gave no token", hash_including(context: "Threads token refresh"))
    end

    # A refresh and a reconnect at the same time would each write a token, and the second write
    # resets the issue time of the first.
    it "answers :busy while another refresh holds the lock, and releases the lock at its end" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_return(http_response({ access_token: "a-renewed-token", expires_in: 60.days.to_i }))

      # ⚠️ The :busy answer must leave the lock of the other process in place.
      $redis.set(described_class::REFRESH_LOCK_KEY, "1", nx: true, ex: 60)
      expect(described_class.new.refresh!).to eq(:busy)
      expect($redis.exists?(described_class::REFRESH_LOCK_KEY)).to be(true)
      expect(HTTParty).not_to have_received(:get)
      $redis.del(described_class::REFRESH_LOCK_KEY)

      expect(described_class.new.refresh!).to eq(:refreshed)
      expect($redis.exists?(described_class::REFRESH_LOCK_KEY)).to be(false)
    end

    it "keeps the stored token when the call raises" do
      connect!(issued_at: 2.days.ago)
      allow(HTTParty).to receive(:get).and_raise(SocketError)

      expect(described_class.new.refresh!).to eq(:failed)
      expect(ThreadsCredentials.fetch.access_token).to eq("a-long-lived-token")
    end
  end

  # ⚠️ An expired token stays in the store, thus `connected?` stays true. `expired?` and `usable?`
  # are what show the difference to the card and to the Social page.
  describe "#expired? and #usable?" do
    it "is usable while the token is inside its window" do
      connect!

      service = described_class.new
      expect(service).to be_connected
      expect(service).not_to be_expired
      expect(service).to be_usable
    end

    it "is connected and not usable once the token expired" do
      connect!
      $redis.hset(ThreadsCredentials::REDIS_KEY, "expires_at", 1.hour.ago.utc.iso8601)

      service = described_class.new
      expect(service).to be_connected
      expect(service).to be_expired
      expect(service).not_to be_usable
    end

    it "is neither with no account" do
      service = described_class.new
      expect(service).not_to be_expired
      expect(service).not_to be_usable
    end
  end

  describe "#disconnect!" do
    # ⚠️ Meta gives no revoke endpoint, thus this is a local removal only.
    it "forgets the account without calling Meta" do
      connect!
      allow(HTTParty).to receive(:post)
      allow(HTTParty).to receive(:get)

      described_class.new.disconnect!

      expect(ThreadsCredentials.connected?).to be(false)
      expect(HTTParty).not_to have_received(:post)
      expect(HTTParty).not_to have_received(:get)
    end
  end

  describe "#post!" do
    let(:url) { "https://example.test/a-post/" }
    let(:key) { "3kabc" }
    let(:container_key) { "threads:container:#{key}" }
    let(:published_key) { "threads:published:#{key}" }

    before do
      connect!
      # ⚠️ The publish waits for the status of the container. Meta answers 400 subcode 4279009 for
      # a publish that comes too early.
      allow(HTTParty).to receive(:get).and_return(http_response({ status: "FINISHED" }))
      allow(HTTParty).to receive(:post) do |endpoint, _options|
        if endpoint.end_with?("/threads")
          http_response({ id: "container-1" })
        else
          http_response({ id: "post-1" })
        end
      end
    end

    def post!(**overrides)
      described_class.new.post!(**{ text: "Read this", url: url, idempotency_key: key }.merge(overrides))
    end

    it "refuses when no account is connected" do
      ThreadsCredentials.clear

      expect { post! }.to raise_error(/not connected/)
    end

    it "refuses a post with no body" do
      expect { post!(text: "  ") }.to raise_error(/empty/)
    end

    # ⚠️ Meta would refuse the container anyway, and the message here says what to do.
    it "refuses to post with an expired token, and calls Meta not at all" do
      $redis.hset(ThreadsCredentials::REDIS_KEY, "expires_at", 1.hour.ago.utc.iso8601)

      expect { post! }.to raise_error(/expired/)
      expect(HTTParty).not_to have_received(:post)
    end

    it "sends the body with no space at its ends" do
      post!(text: "  Read this\n\n")

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(text: "Read this"), timeout: described_class::REQUEST_TIMEOUT)
      )
    end

    # ⚠️ The URL is a link_attachment and it is NOT in the text, thus Meta renders its own preview
    # card and the URL uses none of the 500 characters. Mastodon is the opposite.
    it "makes a TEXT container with the link attached" do
      post!

      expect(HTTParty).to have_received(:post).with(
        "https://graph.threads.net/v1.0/12345/threads",
        hash_including(body: hash_including(media_type: "TEXT", text: "Read this",
                                            link_attachment: url))
      )
    end

    it "keeps the link out of the text" do
      post!

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(text: "Read this"))
      )
    end

    it "attaches nothing when there is no link" do
      post!(url: nil)

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(media_type: "TEXT", text: "Read this"))
      )
      expect(HTTParty).not_to have_received(:post)
        .with(a_string_ending_with("/threads"), hash_including(body: hash_including(:link_attachment)))
    end

    # ⚠️ `topic_tag` is the parameter of Meta, and it takes the words with NO "#": a hash sign
    # belongs to a tag that is in the text.
    it "sends the topic as topic_tag" do
      post!(topic: "Cycling")

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(topic_tag: "Cycling"))
      )
    end

    it "sends no topic_tag for a post with no topic" do
      post!

      expect(HTTParty).not_to have_received(:post)
        .with(a_string_ending_with("/threads"), hash_including(body: hash_including(:topic_tag)))
    end

    describe "the post settings" do
      let(:settings) { { reply_control: "followers_only", review_replies: true, share_to_instagram: true } }
      let(:sent) { [] }
      let(:share_status) { "SUCCESS" }
      # The HTTP status for a container with the share.
      let(:share_code) { 200 }

      before do
        allow(Rails.logger).to receive(:info)
        allow(Rails.logger).to receive(:warn)
        allow(HTTParty).to receive(:post) do |endpoint, options|
          next http_response({ id: "post-1", crossreshare_to_ig_status: share_status }.compact) unless endpoint.end_with?("/threads")

          body = options[:body]
          sent << body.except(:access_token)
          refused = body[:crossreshare_to_ig] && share_code != 200
          refused ? http_response({ error: { message: "No Instagram account" } }, success: false, code: share_code) : http_response({ id: "container-#{sent.length}" })
        end
      end

      def fields(body) = body.slice(:reply_control, :enable_reply_approvals, :crossreshare_to_ig)

      it "sends none for the defaults" do
        post!

        expect(fields(sent.sole)).to be_empty
      end

      it "sends each one, and logs the status of the share" do
        post!(**settings)

        expect(fields(sent.sole)).to eq(reply_control: "followers_only", enable_reply_approvals: true, crossreshare_to_ig: true)
        expect(Rails.logger).to have_received(:info).with(/crossreshare_to_ig_status of post-1: SUCCESS/)
      end

      it "sends them on the parent of a carousel, and not on its photos" do
        photos = %w[a b].map { |name| { url: "https://example.test/#{name}.jpg", alt: "" } }
        post!(url: nil, photos: photos, **settings)

        expect(sent.map { |body| fields(body).size }).to eq([ 0, 0, 3 ])
        expect(sent.last[:media_type]).to eq("CAROUSEL")
      end

      [ "FAILED", nil ].each do |status|
        context "when the status of the share is #{status.inspect}" do
          let(:share_status) { status }

          it "logs it and keeps the post, thus the job does not retry" do
            expect(post!(**settings)).to eq("post-1")
            expect(Rails.logger).to have_received(:warn).with(/crossreshare_to_ig_status of post-1: #{status || "none"}/)
            expect($redis.get(published_key)).to eq("post-1")
          end
        end
      end

      context "when Meta refuses the container, because no Instagram account is linked" do
        let(:share_code) { 400 }

        it "posts with no share, and keeps the other settings" do
          expect(post!(**settings)).to eq("post-1")

          expect(sent.map { |body| fields(body).keys }).to eq([ %i[reply_control enable_reply_approvals crossreshare_to_ig], %i[reply_control enable_reply_approvals] ])
          expect(Rails.logger).to have_received(:warn).with(/posting with no share/)
        end
      end

      context "when Meta has an outage" do
        let(:share_code) { 503 }

        it "raises, thus the retry asks for the share again" do
          expect { post!(**settings) }.to raise_error(/refused the container/)
          expect(sent.length).to eq(1)
        end
      end
    end

    it "publishes the container it made, and answers with the id of the post" do
      expect(post!).to eq("post-1")

      expect(HTTParty).to have_received(:post).with(
        "https://graph.threads.net/v1.0/12345/threads_publish",
        hash_including(body: hash_including(creation_id: "container-1"))
      )
    end

    # ⚠️ Sidekiq redelivers a job whose process died between the publish and the acknowledgement.
    # The id of the post is the answer to that attempt, and no second post.
    it "remembers the published post, thus a retry after the publish posts nothing" do
      expect(post!).to eq("post-1")
      expect($redis.get(published_key)).to eq("post-1")
      expect($redis.ttl(published_key)).to be > 24 * 60 * 60

      expect(HTTParty).to have_received(:post).twice
      expect(post!).to eq("post-1")
      expect(HTTParty).to have_received(:post).twice
    end

    it "keeps a container for longer than the retry window of the job" do
      expect(described_class::CONTAINER_TTL).to be > 24 * 60 * 60
    end

    it "refuses with a permanent error when no token can post, thus the job does not retry" do
      ThreadsCredentials.clear
      expect { post! }.to raise_error(PermanentError, /not connected/)
    end

    it "forgets the container after Meta published it" do
      post!

      expect($redis.get(container_key)).to be_nil
    end

    describe "when the publish fails" do
      before do
        allow(HTTParty).to receive(:post) do |endpoint, _options|
          if endpoint.end_with?("/threads")
            http_response({ id: "container-1" })
          else
            http_response({ error: { message: "not ready" } }, success: false, code: 400)
          end
        end
      end

      it "raises with the message of Meta, thus the job runs again" do
        expect { post! }.to raise_error(/not ready/)
      end

      # ⚠️ Meta gives no idempotency header. The container id stays in Redis, thus the retry
      # publishes the container that this attempt made and does not make a second post.
      it "keeps the container for the retry" do
        expect { post! }.to raise_error(/not ready/)

        expect($redis.get(container_key)).to eq("container-1")
      end

      it "makes no second container on the next attempt" do
        creates = 0
        allow(HTTParty).to receive(:post) do |endpoint, _options|
          if endpoint.end_with?("/threads")
            creates += 1
            http_response({ id: "container-1" })
          else
            http_response({ error: { message: "not ready" } }, success: false, code: 400)
          end
        end

        2.times { expect { post! }.to raise_error(/not ready/) }

        # ⚠️ One create only. The second attempt read the container out of Redis, thus a failure
        # between the two steps cannot leave a new container at each attempt.
        expect(creates).to eq(1)
      end
    end

    # ⚠️ The token goes in the BODY and never in the query string. A container with a `reply_to_id`
    # answered 500 with an empty error body while it was in the query, and Meta puts it in the body
    # in its own example.
    it "sends the access token in the body of each write" do
      post!

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(access_token: "a-long-lived-token"))
      )
      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads_publish"),
        hash_including(body: hash_including(access_token: "a-long-lived-token"))
      )
      expect(HTTParty).not_to have_received(:post).with(anything, hash_including(:query))
    end

    it "names the parent when the post is a reply" do
      post!(reply_to_id: "17900000000000000")

      expect(HTTParty).to have_received(:post).with(
        a_string_ending_with("/threads"),
        hash_including(body: hash_including(reply_to_id: "17900000000000000"))
      )
    end

    describe "the wait for the container" do
      # ⚠️ Meta answers 400 subcode 4279009 for a publish that comes too early, and that reads as
      # "The requested resource does not exist". An earlier version published at once, because a
      # TEXT post uploads nothing. Meta processes a TEXT container as well.
      it "reads the status before it publishes" do
        post!

        expect(HTTParty).to have_received(:get).with(
          "https://graph.threads.net/v1.0/container-1",
          hash_including(query: hash_including(fields: "status,error_message"))
        )
      end

      it "publishes a container that Meta already published" do
        allow(HTTParty).to receive(:get).and_return(http_response({ status: "PUBLISHED" }))

        expect(post!).to eq("post-1")
      end

      # A crash between the publish and the mark leaves a PUBLISHED container. Meta can refuse a
      # second publish of it, and that refusal must reach the retry as an error and not as a post.
      it "raises when Meta refuses to publish a container that it already published" do
        allow(HTTParty).to receive(:get).and_return(http_response({ status: "PUBLISHED" }))
        allow(HTTParty).to receive(:post) do |endpoint, _options|
          endpoint.end_with?("/threads") ? http_response({ id: "container-1" }) : http_response({ error: { message: "already published" } }, success: false, code: 400)
        end

        expect { post! }.to raise_error(/already published|refused/)
        expect($redis.get(published_key)).to be_nil
      end

      # ⚠️ A container in one of these two states can never publish. The id must go, or each retry
      # polls the same dead container for the full 24 hours.
      it "raises for a container that Meta could not process, and forgets it" do
        allow(HTTParty).to receive(:get).and_return(http_response({ status: "ERROR" }))

        expect { post! }.to raise_error(/could not process/)
        expect($redis.get(container_key)).to be_nil
      end

      it "raises for a container that expired, and forgets it" do
        allow(HTTParty).to receive(:get).and_return(http_response({ status: "EXPIRED" }))

        expect { post! }.to raise_error(/expired/)
        expect($redis.get(container_key)).to be_nil
      end

      # ⚠️ It raises and does not publish. The container id stays in Redis, thus the retry of the
      # job waits for the same container and makes no second one.
      it "raises when the container never becomes ready, and keeps it for the retry" do
        allow(HTTParty).to receive(:get).and_return(http_response({ status: "IN_PROGRESS" }))

        expect { post! }.to raise_error(/still not ready/)

        expect($redis.get(container_key)).to eq("container-1")
        expect(HTTParty).not_to have_received(:post).with(a_string_ending_with("threads_publish"), anything)
      end

      # A read that fails is not an answer. One or two count as "not ready"; three in a row mean
      # that Meta is away, and the retry of the job is the wait.
      it "ends the poll after three reads that fail in a row, and keeps the container" do
        allow(HTTParty).to receive(:get).and_return(http_response({}, success: false, code: 500))
        allow(ErrorReporter).to receive(:report_upstream)

        expect { post! }.to raise_error(/did not answer/)
        expect(HTTParty).to have_received(:get).exactly(3).times
        expect($redis.get(container_key)).to eq("container-1")
      end

      it "goes on after a read that fails when the next one answers" do
        answers = [ http_response({}, success: false, code: 500), http_response({}, success: false, code: 500), http_response({ status: "FINISHED" }) ]
        allow(HTTParty).to receive(:get) { answers.shift }
        allow(ErrorReporter).to receive(:report_upstream)

        expect(post!).to eq("post-1")
      end
    end

    it "raises when Meta refuses the container" do
      allow(HTTParty).to receive(:post)
        .and_return(http_response({ error: { message: "bad token" } }, success: false, code: 401))

      expect { post! }.to raise_error(/bad token/)
    end

    describe "the photos" do
      let(:containers_url) { "https://graph.threads.net/v1.0/12345/threads" }
      let(:photos) do
        [ { url: "https://api.example.test/api/social-photos/a/1", alt: "A cat" },
          { url: "https://api.example.test/api/social-photos/b/2", alt: "" },
          { url: "https://api.example.test/api/social-photos/c/3", alt: "A dog" } ]
      end

      before do
        count = 0
        allow(HTTParty).to receive(:post) do |endpoint, _options|
          if endpoint.end_with?("/threads")
            count += 1
            http_response({ id: "container-#{count}" })
          else
            http_response({ id: "post-1" })
          end
        end
      end

      # @return [Array<Hash>] The body of each container request, in order, with no token.
      def container_bodies
        bodies = []
        expect(HTTParty).to have_received(:post).with(containers_url, anything).at_least(:once) do |_url, options|
          bodies << options[:body].except(:access_token)
        end
        bodies
      end

      it "makes one IMAGE container for one photo, with its alt text and no link" do
        post!(url: nil, photos: [ photos.first ], topic: "Running", reply_to_id: "99")

        expect(container_bodies).to eq([
          { media_type: "IMAGE", image_url: photos.first[:url], alt_text: "A cat", text: "Read this",
            topic_tag: "Running", reply_to_id: "99" }
        ])
      end

      it "makes an item for each photo, then a CAROUSEL with the text, the topic, and the reply" do
        post!(url: nil, photos: photos, topic: "Running", reply_to_id: "99")

        bodies = container_bodies
        expect(bodies.first(3)).to eq([
          { media_type: "IMAGE", image_url: photos[0][:url], alt_text: "A cat", is_carousel_item: true },
          { media_type: "IMAGE", image_url: photos[1][:url], is_carousel_item: true },
          { media_type: "IMAGE", image_url: photos[2][:url], alt_text: "A dog", is_carousel_item: true }
        ])
        expect(bodies.last).to eq(media_type: "CAROUSEL", children: "container-1,container-2,container-3",
                                  text: "Read this", topic_tag: "Running", reply_to_id: "99")
        expect(HTTParty).to have_received(:post)
          .with(a_string_ending_with("threads_publish"), hash_including(body: hash_including(creation_id: "container-4")))
      end

      it "waits for the items before it makes the carousel" do
        post!(url: nil, photos: photos)

        %w[container-1 container-2 container-3].each do |id|
          expect(HTTParty).to have_received(:get).with("https://graph.threads.net/v1.0/#{id}", anything)
        end
      end

      it "posts photos with no text" do
        post!(text: "", url: nil, photos: [ photos.first ])

        expect(container_bodies.first).not_to have_key(:text)
      end

      it "cuts the alt text to the limit of Meta" do
        post!(url: nil, photos: [ photos.first.merge(alt: "a" * 1200) ])

        expect(container_bodies.first[:alt_text].length).to eq(described_class::MAX_ALT_TEXT_CHARACTERS)
      end

      it "refuses more photos than a carousel takes" do
        too_many = Array.new(described_class::MAX_CAROUSEL_ITEMS + 1) { photos.first }

        expect { post!(url: nil, photos: too_many) }.to raise_error(PermanentError, /at the most/)
      end

      it "makes no items for a retry that finds the stored container" do
        $redis.set(container_key, "container-9")

        post!(url: nil, photos: photos)

        expect(HTTParty).not_to have_received(:post).with(containers_url, anything)
      end

      # ⚠️ An item is not below the idempotency key. Its failure must not remove the key.
      it "keeps the stored key when an item fails, and names the reason of Meta" do
        allow(HTTParty).to receive(:get)
          .and_return(http_response({ status: "ERROR", error_message: "Could not fetch the image" }))
        $redis.set(container_key, "unrelated")
        allow($redis).to receive(:get).and_call_original
        allow($redis).to receive(:get).with(container_key).and_return(nil)

        expect { post!(url: nil, photos: photos) }.to raise_error(/could not process.*Could not fetch the image/)
        expect($redis.exists?(container_key)).to be(true)
      end
    end
  end
end
