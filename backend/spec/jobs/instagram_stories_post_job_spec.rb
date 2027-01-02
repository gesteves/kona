require "rails_helper"

RSpec.describe InstagramStoriesPostJob do
  let(:instagram) { instance_double(Instagram, post_story!: "story-id") }
  let(:photos) { Array.new(2) { SocialPhotos.new.store(image: "photo", width: 4, height: 3) } }
  let(:stories) do
    photos.each_with_index.map { |id, index| { "key" => "k-#{index}", "photo" => id, "zoom" => 1.5, "x" => 0.1, "y" => nil } }
  end

  before do
    described_class.jobs.clear
    InstagramCommentJob.jobs.clear
    allow(Instagram).to receive(:new).and_return(instagram)
    allow(StoryImage).to receive(:render).and_return("story jpeg")
    stub_env("API_HOST" => "api.example.test")
  end

  it "posts the framed image and then adds the job of the next story, one time" do
    urls = []
    allow(instagram).to receive(:post_story!) { |image_url:, **| urls << image_url }
    2.times { described_class.new.perform(stories) }

    expect(StoryImage).to have_received(:render).with("photo", zoom: 1.5, x: 0.1, y: nil).twice
    expect(instagram).to have_received(:post_story!).with(hash_including(idempotency_key: "k-0")).twice
    expect(SocialPhotos.new.fetch(urls.first[%r{social-photos/(\h{32})/}, 1])).to include(image: "story jpeg", width: 1080, height: 1920)
    expect(described_class.jobs.map { |job| job["args"] }).to eq([ [ stories, 1 ] ])
  end

  it "adds no job after the last story, and none after a failure" do
    described_class.new.perform(stories, 1)
    allow(instagram).to receive(:post_story!).and_raise("down")
    expect { described_class.new.perform(stories) }.to raise_error("down")

    expect(described_class.jobs).to be_empty
  end

  it "adds the job of the comment of a story that has one" do
    described_class.new.perform([ stories[0].merge("comment" => "Hi"), stories[1].merge("comment" => nil) ])
    described_class.new.perform(stories, 1)

    expect(InstagramCommentJob.jobs.map { |job| job["args"] }).to eq([ [ "story-id", "Hi", "k-0" ] ])
  end

  it "goes to the next story with no comment when Meta gave no id" do
    allow(instagram).to receive(:post_story!).and_return(nil)
    described_class.new.perform([ stories[0].merge("comment" => "Hi"), stories[1] ])

    expect(InstagramCommentJob.jobs).to be_empty
    expect(described_class.jobs.size).to eq(1)
  end

  it "fails for good when the photo is gone" do
    SocialPhotos.new.discard(photos)

    expect { described_class.new.perform(stories) }.to raise_error(PermanentError, %r{post 1/2 lost its photo})
    expect(instagram).not_to have_received(:post_story!)
  end

  # ⚠️ A longer retry posts the story a second time.
  it "stops before the image and the state of the story go away" do
    retry_for = described_class.get_sidekiq_options["retry_for"].to_i

    expect(retry_for).to be < SocialPhotos::DRAFT_TTL.to_i
    expect(retry_for).to be < Instagram::STATE_TTL
  end
end
