require "rails_helper"

RSpec.describe InstagramStoryJob do
  let(:instagram) { instance_double(Instagram, post_story!: nil) }

  before do
    allow(Instagram).to receive(:new).and_return(instagram)
    stub_env("API_HOST" => "api.example.test")
  end

  it "gives Instagram the public URL of the image" do
    id = SocialPhotos.new.store(image: "jpeg", width: 1080, height: 1920)
    described_class.new.perform(id, "key")

    expect(instagram).to have_received(:post_story!).with(image_url: SocialPhotos.public_url(id), idempotency_key: "key")
  end

  it "fails for good when the image is gone" do
    expect { described_class.new.perform("a" * 32, "key") }.to raise_error(PermanentError, /is gone/)
    expect(instagram).not_to have_received(:post_story!)
  end

  # ⚠️ A longer retry finds no image, or posts the story a second time.
  it "stops before the image and the state of the story go away" do
    retry_for = described_class.get_sidekiq_options["retry_for"].to_i

    expect(retry_for).to be < SocialPhotos::DRAFT_TTL.to_i
    expect(retry_for).to be < Instagram::STATE_TTL
  end
end
