require "rails_helper"

RSpec.describe "Admin Instagram stories", type: :request do
  include_context "the admin UI"
  include ActiveSupport::Testing::TimeHelpers

  let(:photos) { Array.new(2) { SocialPhotos.new.store(image: "jpeg", width: 4, height: 3) } }
  let(:key) { "a" * 32 }

  before do
    InstagramStoriesPostJob.jobs.clear
    instagram
  end

  def instagram(configured: true, usable: true, expired: false)
    allow_any_instance_of(Instagram).to receive_messages(configured?: configured, usable?: usable, expired?: expired, account_label: "@me")
  end

  def story(id, zoom: "1.5", x: "0.1", y: "-0.2") = { photo: id, zoom: zoom, x: x, y: y }

  def submit(stories: photos.map { |id| story(id) }, **options)
    post "/social/story", params: { key: key, stories: stories, **options }
  end

  def body_words(key, **options) = ERB::Util.html_escape(I18n.t(key, **options))

  it "needs the owner session" do
    submit

    expect(response).to redirect_to("/signin")
    expect(InstagramStoriesPostJob.jobs).to be_empty
  end

  context "with the owner" do
    before { sign_in_as(email: owner_email) }

    describe "GET /social" do
      it "opens on the form that the query string names" do
        get "/social"
        expect(response.body).to match(/data-type="post" >/).and match(/data-type="story" hidden>/)

        get "/social", params: { type: "story" }
        expect(response.body).to match(/data-type="post" hidden>/).and match(/data-type="story" >/)
        expect(response.body).to include('action="/social/story"', "--story-blur: #{StoryImage::BLUR}")
        expect(response.body).not_to include("<button", "<wa-icon")
      end

      it "gives a link to Connected apps, and no form, when the account cannot post" do
        { false => "not_connected", true => "expired" }.each do |expired, message|
          instagram(usable: false, expired: expired)
          get "/social"

          expect(response.body).to include(body_words("admin.social.stories.#{message}"))
          expect(response.body).not_to include('action="/social/story"')
        end
      end

      it "puts the photo of the query string in the two forms, with no framing, and opens on the post" do
        get "/social", params: { photo: photos.first }

        page = Nokogiri::HTML(response.body)
        story = page.at_css('[data-type="story"] .social-story__photos')
        expect(page.css('[data-type="post"] input[name="posts[][photos][]"]').map { |input| input["value"] }).to include(photos.first)
        expect(story.css("input").map { |input| [ input["name"], input["value"].to_s ] })
          .to eq([ [ "stories[][photo]", photos.first ], [ "stories[][zoom]", "" ], [ "stories[][x]", "" ], [ "stories[][y]", "" ] ])
        expect(response.body).to match(/data-type="post" >/).and match(/data-type="story" hidden>/)
      end

      it "puts a photo that is gone in neither form" do
        get "/social", params: { photo: "0" * 32 }

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include("0" * 32)
        expect(Nokogiri::HTML(response.body).css(".social-story__photos .story-photo")).to be_empty
      end

      it "puts the photo in the post form alone when the account cannot post a story" do
        instagram(usable: false)
        get "/social", params: { photo: photos.first }

        expect(response.body.scan(%(value="#{photos.first}")).size).to eq(1)
        expect(response.body).to include(%(name="posts[][photos][]" value="#{photos.first}"))
      end

      it "has no Story choice without the Meta secrets" do
        instagram(configured: false, usable: false)
        get "/social", params: { type: "story" }

        expect(response.body).to match(/data-type="post" >/)
        expect(response.body).not_to include('data-type="story"')
      end
    end

    describe "POST /social/story" do
      it "adds one job for all the photos, in order, and keeps them" do
        submit

        expect(response).to redirect_to("/social?type=story")
        expect(flash[:notice]).to eq(I18n.t("admin.social.stories.sent"))
        expect(InstagramStoriesPostJob.jobs.map { |job| job["args"] }).to eq([ [ [
          { "key" => "#{key}-0", "photo" => photos[0], "zoom" => 1.5, "x" => 0.1, "y" => -0.2, "comment" => nil },
          { "key" => "#{key}-1", "photo" => photos[1], "zoom" => 1.5, "x" => 0.1, "y" => -0.2, "comment" => nil }
        ] ] ])
        expect($redis.ttl("social:photo:#{photos[1]}")).to be > 60.hours.to_i
      end

      it "sends the comment of each photo as the owner typed it" do
        submit(stories: [ story(photos[0]).merge(comment: " Up early,\r\n@friend \"hi\" "), story(photos[1]).merge(comment: " ") ])

        expect(InstagramStoriesPostJob.jobs.first["args"][0].pluck("comment")).to eq([ "Up early,\n@friend \"hi\"", nil ])
      end

      it "refuses a comment that is too long, and keeps it" do
        comment = "a" * (StoryDraft::MAX_COMMENT + 1)
        submit(stories: [ story(photos[0]).merge(comment: comment) ])

        expect(response.body).to include(body_words("admin.social.stories.errors.long_comment", count: StoryDraft::MAX_COMMENT), %(name="stories[][comment]" value="#{comment}"))
        expect(InstagramStoriesPostJob.jobs).to be_empty
      end

      it "posts one time for a double submit, and refuses a key with a wrong shape" do
        2.times { submit }
        expect(InstagramStoriesPostJob.jobs.size).to eq(1)

        post "/social/story", params: { key: "x", stories: [ story(photos[0]) ] }
        expect(response).to have_http_status(:unprocessable_content)
        expect(InstagramStoriesPostJob.jobs.size).to eq(1)
      end

      it "schedules the first story, and keeps the photos until then" do
        travel_to Time.utc(2026, 12, 30, 12) do
          submit(schedule: "1", date: "2027-01-02", time: "09:00", time_zone: "America/Denver")

          expect(InstagramStoriesPostJob.jobs.first["at"]).to eq(Time.utc(2027, 1, 2, 16).to_f)
          expect(flash[:notice]).to eq(I18n.t("admin.social.stories.scheduled", at: "January 2 at 9:00 AM MST"))
          expect($redis.ttl("social:photo:#{photos[0]}")).to be > 5.days.to_i
        end
      end

      it "refuses a draft with a message, and keeps the photos and their framing" do
        submit(schedule: "1", date: "", time: "")

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(body_words("admin.social.errors.no_moment"), photos[1], 'name="stories[][zoom]" value="1.5"')
        expect(response.body).to match(/data-type="story" >/)
        expect(InstagramStoriesPostJob.jobs).to be_empty
      end

      it "refuses no photo, too many photos, a photo that is gone, and an account that cannot post" do
        {
          [] => body_words("admin.social.stories.errors.empty"),
          [ story("x") ] => body_words("admin.social.stories.errors.empty"),
          Array.new(StoryDraft::MAX_STORIES + 1) { story(photos[0]) } => body_words("admin.social.stories.errors.too_many", count: StoryDraft::MAX_STORIES),
          [ story("0" * 32) ] => body_words("admin.social.errors.photo_missing.single")
        }.each do |stories, message|
          submit(stories: stories)
          expect(response.body).to include(message)
        end

        instagram(usable: false)
        submit
        expect(response.body).to include(body_words("admin.social.stories.not_connected"))
        expect(InstagramStoriesPostJob.jobs).to be_empty
      end

      it "ignores a framing that is not a number" do
        submit(stories: [ story(photos[0], zoom: "x", x: "", y: "NaN") ])

        expect(InstagramStoriesPostJob.jobs.first["args"][0][0]).to include("zoom" => nil, "x" => nil, "y" => nil)
      end
    end
  end
end
