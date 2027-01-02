require "rails_helper"

RSpec.describe "Admin scheduled posts", type: :request do
  include_context "the admin UI"

  let(:post_double) { instance_double(ScheduledPost, networks: %w[Bluesky Threads], story?: false, post_now: true, cancel: true) }

  before { allow(ScheduledPost).to receive(:find).and_return(nil) }

  def words(key, **options) = I18n.t("admin.scheduled_posts.flash.#{key}", **options)

  it "needs the owner" do
    post "/social/scheduled/3aaa"
    expect(response).to redirect_to("/signin")

    delete "/social/scheduled/3aaa"
    expect(ScheduledPost).not_to have_received(:find)
  end

  context "with the owner signed in" do
    before do
      sign_in_as(email: owner_email)
      allow(ScheduledPost).to receive(:find).with("3aaa").and_return(post_double)
    end

    it "posts it now" do
      post "/social/scheduled/3aaa"

      expect(post_double).to have_received(:post_now)
      expect(response).to redirect_to("/")
      expect(flash[:notice]).to eq(words("sent", networks: "Bluesky and Threads"))
    end

    it "cancels it" do
      delete "/social/scheduled/3aaa"
      expect(post_double).to have_received(:cancel)
      expect(flash[:notice]).to eq(words("post_canceled"))

      allow(post_double).to receive(:story?).and_return(true)
      delete "/social/scheduled/3aaa"
      expect(flash[:notice]).to eq(words("story_canceled"))
    end

    it "says so when it is gone" do
      post "/social/scheduled/other"
      expect(flash[:alert]).to eq(words("gone"))

      allow(post_double).to receive(:cancel).and_return(false)
      delete "/social/scheduled/3aaa"
      expect(flash[:alert]).to eq(words("gone"))
    end
  end
end
