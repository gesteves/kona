require "rails_helper"

RSpec.describe "Admin course maps", type: :request do
  include_context "the admin UI"

  let(:store) { CourseMapStore.new }
  let(:data) do
    { "id" => "i1", "sport" => "Cycling", "unit" => "imperial", "date" => "2026-06-14", "title" => "Ironman 70.3 Boise – Bike", "distance" => [ "56.5", "mi" ],
      "route" => [ [ 43.6, -116.2, 0.0 ], [ 43.7, -116.1, 9000.0 ] ], "world" => nil, "zwift_without_map" => false }
  end

  def words(key, **options) = ERB::Util.html_escape(I18n.t("admin.course_maps.show.#{key}", **options))

  it "needs the owner" do
    get "/activities/i1/course-map"
    expect(response).to redirect_to("/signin")
  end

  context "with the owner signed in" do
    before { sign_in_as(email: owner_email) }

    it "sends the old addresses to the Activities page" do
      get "/course-maps"
      expect(response).to redirect_to("/activities")

      { "/share-cards" => "/activities", "/share-cards/i1" => "/activities/i1", "/share-cards/i1/course-map" => "/activities/i1/course-map" }.each do |old, new|
        get old
        expect(response).to redirect_to(new)
      end
    end

    describe "the page" do
      it "starts the job one time, and waits for it" do
        2.times { get "/activities/i1/course-map" }

        expect(CourseMapJob.jobs.sole["args"]).to eq([ "i1" ])
        expect(response.body).to include('data-job-status-url-value="/activities/i1/course-map/status"')
        get "/activities/i1/course-map/status"
        expect(response.parsed_body).to eq("i1" => "processing")
      end

      it "has the image and the three fields of each shape, and shows one shape" do
        store.ready("i1", data)
        store.save_settings("i1", { "shape" => "square", "square_x" => 12.0, "finish" => "dnf" })
        get "/activities/i1/course-map"

        page = Nokogiri::HTML(response.body)
        expect(page.at_css("h1").text).to eq("Ironman 70.3 Boise – Bike")
        expect(page.css("[data-format]").to_h { |preview| [ preview["data-format"], preview.key?("hidden") ] }).to eq("landscape" => true, "square" => false)
        expect(page.css('input[type="hidden"][form="course-map-settings"]').pluck("name")).to match_array(CourseMapSettings::VIEWS.values.flat_map(&:values).map { |key| "settings[#{key}]" })
        expect(page.at_css('input[name="settings[square_x]"]')["value"]).to eq("12.0")
        expect(page.at_css('wa-radio-group[name="settings[finish]"]')["value"]).to eq("dnf")
        expect(response.body).to include(words("size", width: 2560, height: 1920), words("size", width: 2560, height: 2560), "Hide first (ft)")
        expect(response.body).not_to match(/<button|<wa-icon|api\.mapbox\.com\/styles/)
      end

      it "says why there is no map" do
        store.ready("i1", data.merge("route" => [], "zwift_without_map" => true))
        get "/activities/i1/course-map"
        expect(response.body).to include(words("no_world"))
        expect(response.body).not_to include("map-editor")

        store.ready("i1", data.merge("route" => []))
        get "/activities/i1/course-map"
        expect(response.body).to include(words("no_gps"))
      end

      it "shows a failure, and gets the activity again" do
        store.failed("i1", "unavailable")
        get "/activities/i1/course-map"
        expect(response.body).to include(ERB::Util.html_escape(I18n.t("admin.share_cards.errors.unavailable")), 'action="/activities/i1/course-map/reload"')

        post "/activities/i1/course-map/reload"
        expect(response).to redirect_to("/activities/i1/course-map")
        expect(store.activity("i1")).to eq({})
      end
    end

    it "saves the changes only, and not in the settings of the card" do
      store.ready("i1", data)
      ShareCardStore.new.save_settings("i1", { "title" => "Mine" })
      patch "/activities/i1/course-map", params: { settings: { shape: "square", finish: "flag", square_zoom: "9", other: "x" } }

      expect(response).to have_http_status(:no_content)
      expect(store.settings("i1")).to eq("shape" => "square", "square_zoom" => 2.0)
      expect(ShareCardStore.new.settings("i1")).to eq("title" => "Mine")
    end

    describe "the images" do
      before do
        store.ready("i1", data)
        stub_const("RenderWait::RENDER_WAIT", 0.2)
        stub_const("RenderWait::RENDER_CHECK", 0.01)
      end

      # Does the work of the worker at once.
      def answer_with(bytes)
        allow(CourseMapRenderJob).to receive(:perform_async) { |_, _, _, key| store.save_image(key, bytes) if bytes }
      end

      it "gives the preview, and the map that the page moves" do
        answer_with("jpeg")
        { "preview" => "landscape", "layer" => "square" }.each do |part, shape|
          get "/activities/i1/course-map/#{part}/#{shape}", params: { settings: { finish: "dnf" } }

          expect(CourseMapRenderJob).to have_received(:perform_async).with("i1", shape, hash_including("finish" => "dnf", "shape" => shape), anything, "#{shape}-#{part}", part)
          expect([ response.body, response.media_type ]).to eq([ "jpeg", "image/jpeg" ])
        end
      end

      it "gives an error status to an <img>" do
        answer_with(nil)
        get "/activities/i1/course-map/preview/square"
        expect(response).to have_http_status(:gateway_timeout)

        answer_with("failed")
        get "/activities/i1/course-map/preview/square"
        expect(response).to have_http_status(:bad_gateway)
      end

      it "downloads the full size of the current shape" do
        answer_with("png")
        post "/activities/i1/course-map/download", params: { settings: { shape: "square" } }

        expect(CourseMapRenderJob).to have_received(:perform_async).with("i1", "square", anything, anything, "square-export", "export")
        expect(response.body).to eq("png")
        expect(response.headers["content-disposition"]).to start_with('attachment; filename="ironman-70-3-boise-bike-course-map.png"')
      end

      it "goes back to the editor with a message when there is no image" do
        answer_with(nil)
        post "/activities/i1/course-map/download"

        expect(response).to redirect_to("/activities/i1/course-map")
        expect(flash[:alert]).to eq(I18n.t("admin.share_cards.show.render_failed"))
      end

      describe "the draft" do
        let(:png) { Vips::Image.black(40, 30).copy(interpretation: :srgb).bandjoin([ 0, 0 ]).pngsave_buffer }
        let(:contentful) { instance_double(ContentfulManagement, create_upload: "up1") }

        before do
          allow(ContentfulManagement).to receive_messages(configured?: true, new: contentful)
          answer_with(png)
        end

        it "fills in a tile on the Images page, and publishes nothing" do
          post "/activities/i1/course-map/draft", params: { settings: { finish: "dnf" } }

          id = response.location[/\?file=(\h{32})\z/, 1]
          expect(StagedUpload.new.fetch(id)).to include(upload_id: "up1", content_type: "image/png", title: "Ironman 70.3 Boise – Bike course map", alt: a_string_including("DNF"))
          expect(contentful).to have_received(:create_upload).with(anything, timeout: Admin::CourseMapsController::UPLOAD_TIMEOUT)
          expect(ContentfulAssetJob.jobs).to be_empty

          follow_redirect!
          tile = Nokogiri::HTML(response.body).at_css("[data-media-upload-target='tiles'] .media-file")
          expect(tile.at_css("[data-file-id]")["value"]).to eq(id)
          expect(tile.at_css("[data-file-title]")["value"]).to eq("Ironman 70.3 Boise – Bike course map")
          expect(tile.at_css("[data-file-alt]")["value"]).to include("56.5 miles", "DNF")
        end

        # ⚠️ A Puma request stops at 20 seconds. The upload can use its limit two times.
        it "has limits that are below the rack-timeout" do
          expect(Admin::CourseMapsController::DRAFT_WAIT + 2 * Admin::CourseMapsController::UPLOAD_TIMEOUT).to be < 20
        end

        it "goes back to the editor with a message when Contentful fails or has no configuration" do
          allow(contentful).to receive(:create_upload).and_raise(Net::ReadTimeout)
          post "/activities/i1/course-map/draft"
          expect(response).to redirect_to("/activities/i1/course-map")
          expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.files.upload_refused"))

          allow(ContentfulManagement).to receive(:configured?).and_return(false)
          post "/activities/i1/course-map/draft"
          expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.unconfigured"))
        end

        it "shows no tile for a file that the owner submitted, or that is gone" do
          id = StagedUpload.new.store(thumbnail: "a", upload_id: "u", file_name: "a.png", content_type: "image/png", width: 1, height: 1)
          UploadLibrary.new.stage(id: id, title: "A", alt: "", file_name: "a.png", thumbnail: nil)

          [ id, "0" * 32, "<b>" ].each do |file|
            get "/contentful/uploads", params: { file: file }
            expect(Nokogiri::HTML(response.body).css("[data-media-upload-target='tiles'] .media-file")).to be_empty
          end
        end
      end
    end
  end
end
