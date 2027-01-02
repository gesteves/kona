require "rails_helper"

RSpec.describe ThreadsPostJob do
  let(:threads) { instance_double(Threads) }
  let(:open_graph) { instance_double(OpenGraph) }
  let(:url) { "https://example.test/a-post/" }

  def post(key, text, link = "")
    { "key" => key, "text" => text, "link" => link }
  end

  before do
    described_class.jobs.clear
    allow(Threads).to receive(:new).and_return(threads)
    allow(threads).to receive(:post!).and_return("17900000000000000")
    allow(OpenGraph).to receive(:new).and_return(open_graph)
    allow(open_graph).to receive(:fetch)
  end

  # ⚠️ Threads attaches the link itself, thus this job reads no og: tags either.
  it "posts the link with the body, and reads no og: tags" do
    described_class.new.perform([ post("3kabc", "Read this", url) ])

    expect(threads).to have_received(:post!)
      .with(text: "Read this", url: url, idempotency_key: "3kabc", reply_to_id: nil, topic: nil, photos: [],
            reply_control: nil, review_replies: false, share_to_instagram: false)
    expect(open_graph).not_to have_received(:fetch)
  end

  # ⚠️ A job from before the post settings has none of these keys, and the example above gives it none.
  it "gives each setting of the post to Threads" do
    described_class.new.perform([ post("3kabc", "Hi").merge("reply_control" => "followers_only", "review_replies" => true,
                                                            "share_to_instagram" => true) ])

    expect(threads).to have_received(:post!)
      .with(hash_including(reply_control: "followers_only", review_replies: true, share_to_instagram: true))
  end

  # ⚠️ Meta takes one topic for each post, thus the composer sends the same one with every post of
  # a thread and this job passes what its own post carries.
  it "gives the topic of a post to Threads" do
    described_class.new.perform([ post("3kabc", "Read this").merge("topic" => "Cycling") ])

    expect(threads).to have_received(:post!).with(hash_including(topic: "Cycling"))
  end

  it "sends no topic for a post that has none" do
    described_class.new.perform([ post("3kabc", "Read this") ])

    expect(threads).to have_received(:post!).with(hash_including(topic: nil))
  end

  describe "the photos" do
    let(:store) { SocialPhotos.new }
    let!(:first) { store.store(image: "\xFF\xD8jpeg".b, width: 4, height: 3) }
    let(:with_photos) { post("3kabc", "A photo").merge("photos" => [ { "id" => first, "alt" => "A cat" } ]) }

    it "gives Threads the signed public URL and the alt text of each photo, and reads no bytes" do
      stub_env("API_HOST" => "api.example.test")
      expect_any_instance_of(SocialPhotos).not_to receive(:fetch)

      described_class.new.perform([ with_photos ])

      expect(threads).to have_received(:post!).with(hash_including(photos: [
        { url: "https://api.example.test/api/social-photos/#{first}/#{SocialPhotos.signature(first)}", alt: "A cat" }
      ]))
    end

    it "fails the post for good when a photo is gone, and posts nothing" do
      stub_env("API_HOST" => "api.example.test")
      store.discard([ first ])

      expect { described_class.new.perform([ with_photos ]) }
        .to raise_error(PermanentError, %r{ThreadsPostJob: post 1/1 lost its photo})
      expect(threads).not_to have_received(:post!)
    end

    # ⚠️ Meta cannot GET a local URL.
    it "fails the post for good with no API_HOST" do
      stub_env("API_HOST" => nil)

      expect { described_class.new.perform([ with_photos ]) }
        .to raise_error(PermanentError, /API_HOST/)
    end
  end

  it "posts with no link at all" do
    described_class.new.perform([ post("3kabc", "No link here") ])

    expect(threads).to have_received(:post!).with(hash_including(url: ""))
  end

  # ⚠️ Meta gives no idempotency header. Threads#post! keeps the media container below this key,
  # thus a retry publishes the container that it made already.
  it "gives the same key to each attempt" do
    2.times { described_class.new.perform([ post("3kabc", "Hi") ]) }

    expect(threads).to have_received(:post!).twice.with(hash_including(idempotency_key: "3kabc"))
  end

  it "raises, thus Sidekiq does the job again" do
    allow(threads).to receive(:post!).and_raise("Threads refused to publish")

    expect { described_class.new.perform([ post("3kabc", "Hi") ]) }.to raise_error(/refused/)
  end

  describe "a thread" do
    let(:thread) { [ post("k1", "One"), post("k2", "Two") ] }

    # ⚠️ The reply goes on the CONTAINER, and the media id of the post above is what names it.
    it "names the post above it and adds the job of the next post" do
      described_class.new.perform(thread)

      expect(threads).to have_received(:post!).with(hash_including(reply_to_id: nil))
      posts, index, reply_to_id = described_class.jobs.first["args"]
      expect(posts.length).to eq(2)
      expect(index).to eq(1)
      expect(reply_to_id).to eq("17900000000000000")
    end

    # ⚠️ It adds the next post AT ONCE. A delay went in here for a 500 on a reply container, on the
    # reasoning that Meta was not ready for the parent. That was wrong: the delay changed nothing,
    # and the token in the query string was the difference. Do not add a wait here again with no
    # evidence for it.
    it "adds the next post with no delay" do
      described_class.new.perform(thread)

      expect(described_class.jobs.first["at"]).to be_nil
    end

    # ⚠️ Meta has no idempotency on its side. A retry that comes after the enqueue would add the
    # next job a second time, and two jobs below one key there are two true posts.
    it "adds the job of the next post one time only, however many times this job runs" do
      described_class.new.perform(thread)
      described_class.new.perform(thread)

      expect(described_class.jobs.size).to eq(1)
    end

    it "adds no job after the last post" do
      described_class.new.perform(thread, 1, "17900000000000000")

      expect(threads).to have_received(:post!)
        .with(hash_including(idempotency_key: "k2", reply_to_id: "17900000000000000"))
      expect(described_class.jobs).to be_empty
    end
  end
end
