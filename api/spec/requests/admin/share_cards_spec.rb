require "rails_helper"

RSpec.describe "Admin share cards", type: :request do
  include_context "the admin UI"

  let(:store) { ShareCardStore.new }

  def words(key, **options) = ERB::Util.html_escape(I18n.t("admin.share_cards.#{key}", **options))

  it "needs the owner" do
    %w[/activities /activities/list /activities/latest /activities/i1 /activities/i1/thumbnail].each do |path|
      get path
      expect(response).to redirect_to("/signin")
    end
  end

  context "with the owner signed in" do
    before { sign_in_as(email: owner_email) }

    # ⚠️ An upstream failure must not take the page down, thus only the frame reads Intervals.icu.
    it "renders the index with no upstream request" do
      expect(Intervals).not_to receive(:new)
      get "/activities"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('src="/activities/list"', 'name="sport"')
      expect(response.body).not_to match(/<button|<wa-icon/)
    end

    # ⚠️ A copy of a page with a form that saves would save old values after Back.
    it "lets Turbo keep a copy of the list, and not of a card" do
      get "/activities"
      expect(response.body).not_to include("turbo-cache-control")

      store.ready("i1", share_card_data)
      get "/activities/i1"
      expect(response.body).to include('name="turbo-cache-control" content="no-cache"')
    end

    it "keeps the sport filter after a search, and ignores one that it does not know" do
      { "swims" => "swims", "<b>" => "all" }.each do |sport, value|
        get "/activities", params: { q: "a", sport: sport }
        expect(Nokogiri::HTML(response.body).at_css('wa-radio-group[name="sport"]')["value"]).to eq(value)
      end
    end

    describe "GET /activities/list" do
      let(:activities) do
        [ { id: "i1", type: "Ride", name: "Zwift - TrainerRoad: Boarstone +1", start_date_local: "2026-11-20T10:00:00", moving_time: 7248 },
          { id: "i2", type: "WeightTraining", name: "Gym", start_date_local: "2026-11-21T10:00:00" },
          { id: "3", type: "Run", name: "Hidden", _note: "STRAVA", start_date_local: "2026-11-22T10:00:00" } ]
      end
      let(:intervals) { instance_double(Intervals, activities!: activities, distance_unit: :metric) }

      before { allow(Intervals).to receive(:new).and_return(intervals) }

      it "lists the activities that a card supports" do
        get "/activities/list", params: { before: "2026-12-01" }

        expect(intervals).to have_received(:activities!).with(oldest: Date.new(2026, 11, 18), newest: Date.new(2026, 12, 1))
        expect(response.body).to include("TrainerRoad: Boarstone +1", "2:00:48", 'href="/activities/i1"', 'data-filter="rides"', words("latest.make"))
        expect(response.body).not_to include("Zwift - ", "Gym", "Hidden", words("latest.open"))

        store.save_settings("i1", {})
        get "/activities/list"
        expect(response.body).to include(words("latest.open"))
      end

      it "gives the button of the course map to an activity with GPS data only" do
        activities.replace([ { id: "i1", type: "VirtualRide", name: "A", start_date_local: "2026-11-20T10:00:00", stream_types: %w[time latlng] },
                             { id: "i2", type: "Swim", name: "B", start_date_local: "2026-11-21T10:00:00", stream_types: %w[time] } ])
        get "/activities/list"
        expect(response.body).to include('href="/activities/i1/course-map"', words("latest.make_map"))
        expect(response.body).not_to include("/activities/i2/course-map", words("latest.open_map"))

        # A card and a map of one activity have separate settings.
        CourseMapStore.new.save_settings("i1", {})
        get "/activities/list"
        expect(response.body).to include(words("latest.open_map"))
        expect(response.body).not_to include(words("latest.open"))
      end

      it "puts a frame for the older activities in the frame of its group" do
        get "/activities/list", params: { before: "2026-12-01" }

        frame = Nokogiri::HTML(response.body).at_css("turbo-frame#share-card-activities-2026-12-01 turbo-frame#share-card-activities-2026-11-17")
        form = frame.at_css('form[action="/activities/list"][data-turbo-frame="share-card-activities-2026-11-17"]')
        expect(form.at_css('input[name="before"]')["value"]).to eq("2026-11-17")
        expect(form.text).to include(I18n.t("admin.share_cards.activities.older"))
      end

      it "says so when there are none, and when Intervals.icu fails" do
        allow(intervals).to receive(:activities!).and_return([])
        get "/activities/list"
        expect(response.body).to include(words("activities.empty"))

        allow(intervals).to receive(:activities!).and_raise(SocketError)
        get "/activities/list"
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(words("activities.failed"), '<turbo-frame id="share-card-activities"')

        get "/activities/list", params: { before: "2026-12-01" }
        expect(response.body).to include('<turbo-frame id="share-card-activities-2026-12-01"', 'name="before" value="2026-12-01"')
      end
    end

    describe "GET /activities/latest" do
      let(:activities) do
        (1..6).map { |day| { id: "i#{day}", type: "Ride", name: "Ride #{day}", start_date_local: "2026-12-0#{day}T10:00:00", moving_time: 3600, stream_types: %w[latlng] } }
      end
      let(:intervals) { instance_double(Intervals, activities!: activities, distance_unit: :metric) }

      before { allow(Intervals).to receive(:new).and_return(intervals) }

      it "gives the four newest, with a map for the first only" do
        store.save_settings("i5", {})
        get "/activities/latest"

        expect(response.body.scan(/>Ride (\d)<\/h3>/).flatten).to eq(%w[6 5 4 3])
        expect(response.body.scan(/<img src="([^"]+)"/).flatten).to eq([ "/activities/i6/thumbnail" ])
        expect(response.body.scan(words("latest.open")).length).to eq(1)
        # A visit starts the job of a card.
        expect(response.body).to include('data-turbo-prefetch="false"')
      end

      it "gives the button of the course map to an activity with GPS data only" do
        activities.last(2).each { |activity| activity[:stream_types] = %w[time] }
        CourseMapStore.new.save_settings("i3", {})
        get "/activities/latest"

        page = Nokogiri::HTML(response.body)
        expect(page.css('wa-button[href$="/course-map"]').pluck("href")).to eq(%w[/activities/i4/course-map /activities/i3/course-map])
        expect(page.at_css('wa-button[href="/activities/i4/course-map"]').text).to include(words("latest.make_map"), "Ride 4")
        expect(page.at_css('wa-button[href="/activities/i3/course-map"]').text).to include(words("latest.open_map"), "Ride 3")
        # A card and a map of one activity have separate settings.
        expect(response.body).not_to include(words("latest.open"))
      end

      it "puts the map button of the newest activity after its card button" do
        get "/activities/latest"

        buttons = Nokogiri::HTML(response.body).css("article wa-button")
        expect(buttons.pluck("href", "variant", "appearance")).to eq([ %w[/activities/i6 brand accent], %w[/activities/i6/course-map neutral outlined] ])
      end

      it "says so when there are none, and when Intervals.icu fails" do
        allow(intervals).to receive(:activities!).and_return([])
        get "/activities/latest"
        expect(response.body).to include(words("latest.empty"))

        allow(intervals).to receive(:activities!).and_raise(SocketError)
        get "/activities/latest"
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(words("activities.failed"), '<turbo-frame id="latest-activities"')
      end
    end

    describe "GET /activities/:id/thumbnail" do
      it "sends the map, and starts no job for one that is there" do
        store.save_thumbnail("i1", "jpeg")
        get "/activities/i1/thumbnail"

        expect(response.media_type).to eq("image/jpeg")
        expect(response.headers["Cache-Control"]).to eq("no-store")
        expect(ActivityMapJob.jobs).to be_empty
      end

      it "gives a 404 for an activity with no map, and a 504 when no worker answers" do
        stub_const("RenderWait::RENDER_WAIT", 0)
        get "/activities/i1/thumbnail"
        expect(response).to have_http_status(:gateway_timeout)
        expect(ActivityMapJob.jobs.sole["args"]).to eq([ "i1" ])

        store.fail_thumbnail("i1")
        get "/activities/i1/thumbnail"
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "the search" do
      let(:ride) { { id: "i1", type: "Ride", name: "Escape from Alcatraz – Bike", start_date_local: "2026-06-07T08:00:00", moving_time: 3600 } }
      let(:intervals) { instance_double(Intervals, search_activities!: [ { id: "i1" } ], activities_by_id!: [ ride ], distance_unit: :metric) }

      before { allow(Intervals).to receive(:new).and_return(intervals) }

      it "gives the text to the frame and keeps it in the field" do
        get "/activities", params: { q: " alcatraz " }

        expect(response.body).to include('src="/activities/list?q=alcatraz"', 'value="alcatraz"')
      end

      it "finds activities by title" do
        get "/activities/list", params: { q: "alcatraz" }

        expect(intervals).to have_received(:search_activities!).with("alcatraz")
        expect(intervals).to have_received(:activities_by_id!).with([ "i1" ])
        expect(response.body).to include("Escape from Alcatraz – Bike")
        expect(response.body).not_to include(words("activities.older"))
      end

      it "finds one activity by its id, with the i and without it" do
        allow(intervals).to receive_messages(search_activities!: [], activities_by_id!: [])
        allow(intervals).to receive(:activity!).with("i1").and_return(ride)
        allow(intervals).to receive(:activity!).with("1").and_raise(ApplicationService::HttpError.new(404, "", "Intervals.icu"))

        %w[i1 I1 1].each do |id|
          get "/activities/list", params: { q: id }
          expect(response.body.scan('href="/activities/i1"').size).to eq(1)
        end
      end

      it "finds one activity by its Intervals.icu URL, and does not search the titles" do
        allow(intervals).to receive(:activity!).with("i1").and_return(ride)

        %w[https://intervals.icu/activities/i1 intervals.icu/activities/i1/data?tab=1].each do |url|
          get "/activities/list", params: { q: url }
          expect(response.body).to include('href="/activities/i1"')
        end
        expect(intervals).not_to have_received(:search_activities!)
      end

      it "says so when nothing matches" do
        allow(intervals).to receive_messages(search_activities!: [], activities_by_id!: [])
        get "/activities/list", params: { q: "<b>" }

        expect(response.body).to include(words("activities.no_match"))
      end
    end

    describe "GET /activities/:id" do
      it "starts the job one time, and waits for it" do
        2.times { get "/activities/i1" }

        expect(ShareCardJob.jobs.size).to eq(1)
        expect(response.body).to include(words("show.preparing"), 'data-job-status-url-value="/activities/i1/status"')
      end

      it "shows the cause of a failure, and a way to try again" do
        store.failed("i1", "not_found")
        get "/activities/i1"

        expect(response.body).to include(words("errors.not_found"), 'action="/activities/i1/reload"')
      end

      it "renders the form and the two images" do
        store.ready("i1", share_card_data)
        store.save_settings("i1", { "hide_first" => 150.0 })
        get "/activities/i1"

        expect(response.body).to include('src="/activities/i1/preview/story"', 'src="/activities/i1/preview/post"',
                                         'value="Boarstone +1"', 'value="150"', words("show.hide_first", unit: "m"), words("charts.heading"), words("stats.limit"),
                                         'name="settings[stats][]" value="power"', 'name="settings[charts][]" value="heart_rate"',
                                         'data-card-map-url-value="/activities/i1/map/post"', 'form="share-card-settings" name="settings[post_zoom]" value="0.0"')
        expect(response.body).not_to match(/<button|<wa-icon/)
      end

      it "shows the card of the aspect ratio of the owner, and gets no image for the other" do
        store.ready("i1", share_card_data)
        store.save_settings("i1", { "format" => "post" })
        get "/activities/i1"

        cards = Nokogiri::HTML(response.body).css(".share-card")
        expect(cards.to_h { |card| [ card["data-format"], card.key?("hidden") ] }).to eq("story" => true, "post" => false, "square" => true, "wide" => true, "stats" => true, "stats_row" => true)
        expect(cards.css("img.share-card__image").map { |image| image["loading"] }).to all(eq("lazy"))
      end

      it "lists the stats on the card first, in the order of the owner" do
        store.ready("i1", share_card_data)
        store.save_settings("i1", { "stats" => %w[load time] })
        get "/activities/i1"

        rows = Nokogiri::HTML(response.body).css("wa-tab-panel[name=stats] .card-choice")
        expect(rows.map { |row| row.at_css("wa-checkbox")["value"] }).to eq(%w[load time distance climbing power intensity])
        expect(rows.map { |row| row.key?("data-on") }).to eq([ true, true, false, false, false, false ])
        expect(rows.first.text).to include("116", I18n.t("admin.js.card_choices.reorder", name: I18n.t("admin.share_cards.stats.load"), position: 1, count: 2))
      end

      it "shows a draft button for each format but the stats ones, and no story button" do
        store.ready("i1", share_card_data)
        ShareCardRenderer::FORMATS.each_key do |format|
          store.save_settings("i1", { "format" => format })
          get "/activities/i1"

          page = Nokogiri::HTML(response.body)
          shown = page.css(".card-editor__actions form:not([hidden])")
          expected = ShareCardSettings::STATS_FORMATS.include?(format) ? [] : [ "/activities/i1/post/#{format}" ]
          expect(shown.map { |form| form["action"] }).to eq(expected)
          expect(shown.map { |form| form.text.strip }).to all(eq(words("show.compose")))
          expect(page.css('.card-editor__actions [data-share-card-target="share"]').size).to eq(1)
          expect(page.css(".card-editor__menu wa-dropdown-item").map { |item| item["value"] }).to eq([ "share-card-reset" ])
        end
      end

      it "hides the controls that the stats format does not use, and has no maximum of stats" do
        store.ready("i1", share_card_data)
        counts = lambda do
          get "/activities/i1"
          page = Nokogiri::HTML(response.body)
          %w([data-share-card-target="formatOnly"][hidden] .share-card[data-format="stats"]:not([hidden]) wa-checkbox[disabled]).map { |css| page.css(css).size }
        end

        expect(counts.call).to eq([ 0, 0, 2 ])
        store.save_settings("i1", { "format" => "stats" })
        expect(counts.call).to eq([ 3, 1, 0 ])
        store.save_settings("i1", { "format" => "stats_row" })
        expect(counts.call).to eq([ 3, 0, 0 ])
        store.save_settings("i1", { "format" => "square" })
        expect(counts.call).to eq([ 1, 0, 2 ])
        expect(response.body).not_to include("/activities/i1/map/stats", "/activities/i1/map/square", "/activities/i1/post/stats")
      end

      it "shows only the controls that the activity can use" do
        store.ready("i1", share_card_data("sport" => "Swimming", "route" => [], "world" => nil))
        get "/activities/i1"
        expect(response.body).not_to include("settings[show_map]", "settings[story_x]", words("charts.limit"), words("show.rewrite"))

        stub_env("ANTHROPIC_API_KEY" => "sk-test")
        store.ready("i1", share_card_data("planned" => "2x20", "world" => nil))
        get "/activities/i1"
        expect(response.body).to include("settings[map_style]", words("show.rewrite"))
      end

      it "gives a 404 for an id that is not one of Intervals.icu" do
        get "/activities/nope"
        expect(response).to have_http_status(:not_found)
      end
    end

    it "gives the status of the job" do
      store.claim("i1")
      get "/activities/i1/status"

      expect(response.parsed_body).to eq("i1" => "processing")
    end

    it "gets a ready activity again after a confirmation, and removes the changes of the owner" do
      store.ready("i1", share_card_data)
      store.save_settings("i1", { "title" => "Mine" })
      store.save_summary("i1", "Old")
      get "/activities/i1"
      expect(response.body).to include(words("show.reset"), words("show.reset_text"), 'data-dialog="open share-card-reset"', 'action="/activities/i1/reset"')

      post "/activities/i1/reset"
      expect(response).to redirect_to("/activities/i1")
      get "/activities/i1"
      expect(ShareCardJob.jobs.size).to eq(1)
      expect([ store.settings("i1"), store.summary("i1") ]).to eq([ {}, nil ])
    end

    it "gets the activity again after a failure, and keeps the changes of the owner" do
      store.save_settings("i1", { "title" => "Mine" })
      store.failed("i1", "unavailable")
      post "/activities/i1/reload"

      expect(response).to redirect_to("/activities/i1")
      expect(store.activity("i1")).to eq({})
      expect(store.settings("i1")).to eq("title" => "Mine")
    end

    it "saves only the settings that changed, from a POST with _method=patch" do
      store.ready("i1", share_card_data)
      post "/activities/i1", params: { _method: "patch", settings: { title: "Mine", show_map: "1", stats: [ "", "time" ], other: "x" } }

      expect(response).to have_http_status(:no_content)
      expect(store.settings("i1")).to eq("title" => "Mine", "stats" => %w[time])
    end

    it "starts the next card with the style and the format that the owner selected last" do
      %w[i1 i2 i3].each { |id| store.ready(id, share_card_data) }
      patch = ->(id, settings) { post "/activities/#{id}", params: { _method: "patch", settings: settings } }
      patch.("i1", { title: "Old", style: "light", format: "story" })
      patch.("i2", { style: "dark", format: "square" })
      # An edit of the text of the old card is not a new choice.
      patch.("i1", { title: "New", style: "light", format: "story" })

      expect(store.settings("i3")).to eq("style" => "dark", "format" => "square")
      expect(store.settings("i1")).to eq("title" => "New")
    end

    describe "POST /activities/:id/summary" do
      before { store.ready("i1", share_card_data("planned" => "2x20 @ 90%")) }

      it "replaces the subtitle, and the edit of the owner goes away" do
        store.save_settings("i1", { "subtitle" => "Old", "title" => "Mine" })
        allow(ActivityDescription::Llm).to receive(:planned_summary).and_return("2×20-min at 90% FTP")
        post "/activities/i1/summary"

        # ⚠️ Without these limits, the call can last longer than the rack-timeout.
        expect(ActivityDescription::Llm).to have_received(:planned_summary).with("2x20 @ 90%", limits: { timeout: 15, max_retries: 0 })
        expect(response.parsed_body).to eq("summary" => "2×20-min at 90% FTP")
        expect(store.data("i1")["subtitle"]).to eq("2×20-min at 90% FTP")
        expect(store.settings("i1")).to eq("title" => "Mine")
      end

      it "says so when Claude fails" do
        allow(ActivityDescription::Llm).to receive(:planned_summary).and_raise("overloaded")
        post "/activities/i1/summary"

        expect(response).to have_http_status(:bad_gateway)
        expect(response.parsed_body).to eq("error" => I18n.t("admin.share_cards.summary.failed"))
      end
    end

    describe "the images" do
      before do
        store.ready("i1", share_card_data)
        stub_const("RenderWait::RENDER_WAIT", 0.2)
        stub_const("RenderWait::RENDER_CHECK", 0.01)
      end

      # Does the work of the worker at once.
      def answer_with
        allow(ShareCardRenderJob).to receive(:perform_async) { |_, _, _, key| yield key }
      end

      it "gives the PNG that the worker makes" do
        answer_with { |key| store.save_image(key, "png") }
        get "/activities/i1/preview/story", params: { settings: { title: "Mine" } }

        expect(ShareCardRenderJob).to have_received(:perform_async).with("i1", "story", hash_including("title" => "Mine"), anything, "story", "card")
        expect(response.body).to eq("png")
        expect(response.headers.slice("content-type", "cache-control")).to eq("content-type" => "image/png", "cache-control" => "no-store")
      end

      # ⚠️ Each wait holds one of the three Puma threads.
      it "stops the wait when a later edit asks for a different image" do
        stub_const("RenderWait::RENDER_WAIT", 60)
        answer_with { |_| store.want_image("i1", "story", "later") }
        get "/activities/i1/preview/story"

        expect(response).to have_http_status(:gateway_timeout)
      end

      it "ends the older wait also when the new image is ready" do
        answer_with { |key| store.save_image(key, "png") }
        2.times { get "/activities/i1/preview/story" }
        key = store.image_key(share_card_data, ShareCardSettings.new(share_card_data).for_format("story"), "story")
        store.want_image("i1", "story", "older")
        get "/activities/i1/preview/story"

        expect(store.image_wanted?("i1", "story", key)).to be(true)
        expect(ShareCardRenderJob).to have_received(:perform_async).once
      end

      it "gives the map that the page moves, and does not stop the image of the card" do
        answer_with { |key| store.save_image(key, "jpeg") }
        store.want_image("i1", "story", "card")
        get "/activities/i1/map/story", params: { settings: { story_x: "20" } }

        expect(ShareCardRenderJob).to have_received(:perform_async).with("i1", "story", hash_including("story_x" => 20.0), anything, "story-map", "map")
        expect([ response.body, response.media_type ]).to eq([ "jpeg", "image/jpeg" ])
        expect(store.image_wanted?("i1", "story", "card")).to be(true)
      end

      it "does not make the Post again after a move of the Story map" do
        answer_with { |key| store.save_image(key, "png") }
        [ "0", "20" ].each { |x| get "/activities/i1/preview/post", params: { settings: { story_x: x } } }

        expect(ShareCardRenderJob).to have_received(:perform_async).once
      end

      it "names the image after the title" do
        answer_with { |key| store.save_image(key, "png") }
        get "/activities/i1/preview/post"

        expect(response.headers["content-disposition"]).to include('inline; filename="boarstone-1-post.png"')
      end

      it "starts a social post with the card and its alt text" do
        png = Vips::Image.black(108, 135, bands: 3).copy(interpretation: :srgb).pngsave_buffer
        answer_with { |key| store.save_image(key, png) }
        post "/activities/i1/post/post?settings[title]=Mine"

        id = response.location[/photo=(\h{32})\z/, 1]
        expect(response).to redirect_to("/social?photo=#{id}")
        expect(SocialPhotos.new.fetch(id)).to include(width: 108, height: 135, image: start_with("\xFF\xD8".b))
        expect(SocialPhotos.new.alt(id)).to start_with("Summary of a ").and include(" Mine. ")
      end

      it "names no map in the alt text of the square card" do
        png = Vips::Image.black(108, 108, bands: 3).copy(interpretation: :srgb).pngsave_buffer
        answer_with { |key| store.save_image(key, png) }
        alts = %w[square wide].map do |format|
          post "/activities/i1/post/#{format}"
          SocialPhotos.new.alt(response.location[/photo=(\h{32})\z/, 1])
        end

        expect(alts).to match([ satisfy { |alt| alt.exclude?("Map of") }, include("Map of") ])
      end

      it "goes back to the card with a message when there is no image for the post" do
        answer_with { |key| store.fail_image(key) }
        post "/activities/i1/post/story"

        expect(response).to redirect_to("/activities/i1")
        expect(flash[:alert]).to eq(I18n.t("admin.share_cards.show.render_failed"))
      end

      it "gives an error when the render fails, when no worker answers, and when the data is gone" do
        answer_with { |key| store.fail_image(key) }
        get "/activities/i1/preview/story"
        expect(response).to have_http_status(:bad_gateway)

        answer_with { |_| nil }
        get "/activities/i1/preview/post"
        expect(response).to have_http_status(:gateway_timeout)

        store.forget("i1")
        get "/activities/i1/preview/story"
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
