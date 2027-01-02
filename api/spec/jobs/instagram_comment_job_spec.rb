require "rails_helper"

RSpec.describe InstagramCommentJob do
  it "posts the comment on the story" do
    instagram = instance_double(Instagram, post_comment!: nil)
    allow(Instagram).to receive(:new).and_return(instagram)
    described_class.new.perform("story-id", "Hi", "k-0")

    expect(instagram).to have_received(:post_comment!).with(story_id: "story-id", message: "Hi", idempotency_key: "k-0")
  end

  # ⚠️ A longer retry posts the comment a second time.
  it "stops before the mark of the comment goes away" do
    expect(described_class.get_sidekiq_options["retry_for"].to_i).to be < Instagram::STATE_TTL
  end
end
