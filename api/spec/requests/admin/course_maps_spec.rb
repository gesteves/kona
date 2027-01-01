require "rails_helper"

RSpec.describe "Admin course maps", type: :request do
  include_context "the admin UI"
  let(:library) { instance_double(TrackLibrary) }

  let(:ready_track) do
    {
      "id" => "morning_run_abc",
      "title" => "2026 Morning Run",
      "activity_type" => "Running",
      "status" => "ready",
      "uploaded_at" => "2026-07-25T13:32:14Z",
      "tileset_id" => "testuser.morning_run_abc",
      "source_layer" => "track",
      "bounds" => { "min_lon" => 10.0, "max_lon" => 11.0, "min_lat" => 50.0, "max_lat" => 51.0 },
      "start_coord" => [ 10.0, 50.0 ],
      "end_coord" => [ 11.0, 51.0 ],
      "settings" => StaticMap.defaults_for("pitch")
    }
  end

  before do
    stub_env("MAPBOX_USERNAME" => "testuser", "MAPBOX_SECRET_TOKEN" => "sk.test-token")
    allow(TrackLibrary).to receive(:new).and_return(library)
    allow(library).to receive(:all).and_return([])
    allow(library).to receive(:find).and_return(nil)
  end

  def sign_in! = sign_in_as(email: owner_email)

  def gpx_upload(name = "track.gpx")
    Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/track.gpx"), "application/gpx+xml", original_filename: name)
  end

  describe "GET /course-maps" do
    before { sign_in! }

    it "renders an empty state when nothing has been uploaded" do
      get "/course-maps"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(ERB::Util.html_escape(I18n.t("admin.course_maps.index.empty")))
    end

    # A page in a group marks itself in the sidebar in the same way as a page that is not in a
    # group. The group is a caption and not a control, thus nothing else is different.
    it "marks its own nav link as the current page" do
      get "/course-maps"

      expect(response.body).to match(/<wa-button[^>]*href="\/course-maps"[^>]*appearance="filled"/)
      expect(response.body).to include('aria-current="page"')
    end

    it "lists a track with its day, its sport icon, and a link to the editor" do
      allow(library).to receive(:all).and_return([ ready_track ])

      get "/course-maps"

      row = Nokogiri::HTML(response.body).at(".track-list__item")
      expect(row.at("h2 a[href='/course-maps/morning_run_abc']").text).to eq("2026 Morning Run")
      expect(row.text).to include(t_before("admin.course_maps.details.on_date", :date))
      expect(row.css("wa-dropdown-item").map { |item| item["value"] }).to eq(%w[map-download-morning_run_abc map-delete-morning_run_abc])
      expect(row.at("form#map-download-morning_run_abc")["data-turbo"]).to eq("false")
    end

    it "shows a spinner and no link while Mapbox is still publishing" do
      allow(library).to receive(:all).and_return([ ready_track.merge("status" => "processing") ])

      get "/course-maps"

      row = Nokogiri::HTML(response.body).at(".track-list__item")
      expect(row.text).to include(I18n.t("admin.course_maps.index.publishing"))
      expect(row.at("wa-spinner")).to be_present
      expect(row.at("h2 a")).to be_nil
      expect(row.css("wa-dropdown-item").map { |item| item["value"] }).to eq(%w[map-delete-morning_run_abc])
    end

    it "surfaces why a track failed" do
      allow(library).to receive(:all).and_return([ ready_track.merge("status" => "failed", "error" => "bad geometry") ])

      get "/course-maps"

      row = Nokogiri::HTML(response.body).at(".track-list__item--failed")
      expect(row.text).to include(I18n.t("admin.course_maps.details.failed"), "bad geometry")
      expect(row.at("form[action='/course-maps/morning_run_abc'] input[name='_method']")["value"]).to eq("delete")
    end

    # ⚠️ This is the one admin page whose main function needs the worker. Locally the worker is
    # optional, thus without this check a track stays at "Processing" for all time and nothing says
    # why.
    it "says so when nothing is draining the queue" do
      allow(library).to receive(:all).and_return([ ready_track.merge("status" => "processing") ])
      allow(Sidekiq::ProcessSet).to receive(:new).and_return(instance_double(Sidekiq::ProcessSet, size: 0))

      get "/course-maps"

      expect(response.body).to include(t_before("admin.course_maps.index.no_worker_html", :command))
    end

    it "stays quiet about the worker when one is running" do
      allow(library).to receive(:all).and_return([ ready_track.merge("status" => "processing") ])
      allow(Sidekiq::ProcessSet).to receive(:new).and_return(instance_double(Sidekiq::ProcessSet, size: 1))

      get "/course-maps"

      expect(response.body).not_to include(t_before("admin.course_maps.index.no_worker_html", :command))
    end

    # No track is in the publish state, thus the worker does not matter. Do not do the Redis read.
    it "doesn't check the worker when nothing is processing" do
      allow(library).to receive(:all).and_return([ ready_track ])
      expect(Sidekiq::ProcessSet).not_to receive(:new)

      get "/course-maps"
    end

    it "says so when Mapbox isn't configured" do
      stub_env("MAPBOX_SECRET_TOKEN" => nil)

      get "/course-maps"

      expect(response.body).to include("MAPBOX_SECRET_TOKEN")
      expect(Nokogiri::HTML(response.body).at("wa-file-input")["disabled"]).not_to be_nil
    end

    # ⚠️ Use a Web Awesome component in place of a native element. A plain <button> means that a
    # `button_to` came into the code.
    it "renders actions as Web Awesome buttons, not native ones" do
      allow(library).to receive(:all).and_return([ ready_track ])

      get "/course-maps"

      expect(response.body).to include("<wa-button type=\"submit\"")
      expect(response.body).not_to include("<button")
    end

    it "never lets an admin page be stored or indexed" do
      get "/course-maps"

      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
      expect(response.headers["CDN-Cache-Control"]).to be_nil
    end
  end

  describe "POST /course-maps" do
    before do
      sign_in!
      allow(library).to receive(:stage).and_return("morning_run_abc")
    end

    it "parses the upload, stages it, and queues the publish" do
      post "/course-maps", params: { gpx_files: [ gpx_upload ] }

      expect(library).to have_received(:stage).with(instance_of(GpxTrack))
      expect(MapTilesetJob).to have_enqueued_sidekiq_job("morning_run_abc")
      expect(response).to have_http_status(:see_other)
      expect(flash[:notice]).to include("Ironman 70.3 Boise")
    end

    it "takes several files at once" do
      post "/course-maps", params: { gpx_files: [ gpx_upload("a.gpx"), gpx_upload("b.gpx") ] }

      expect(library).to have_received(:stage).twice
    end

    it "refuses a file that isn't a GPX" do
      post "/course-maps", params: { gpx_files: [ gpx_upload("notes.txt") ] }

      expect(library).not_to have_received(:stage)
      expect(flash[:alert]).to eq(I18n.t("admin.course_maps.flash.not_gpx", files: "notes.txt"))
    end

    it "refuses more files than it will take at once" do
      post "/course-maps", params: { gpx_files: Array.new(11) { gpx_upload } }

      expect(library).not_to have_received(:stage)
      expect(flash[:alert]).to include(I18n.t("admin.course_maps.flash.too_many", count: Admin::CourseMapsController::MAX_FILES))
    end

    it "asks for a file when none was chosen" do
      post "/course-maps", params: {}

      expect(flash[:alert]).to include(I18n.t("admin.course_maps.flash.no_files"))
    end

    # An empty file field posts a blank string, and a request that a person makes can post each
    # content.
    it "ignores a value that isn't an upload at all" do
      post "/course-maps", params: { gpx_files: [ "", "not-a-file" ] }

      expect(library).not_to have_received(:stage)
      expect(flash[:alert]).to include(I18n.t("admin.course_maps.flash.no_files"))
    end

    # One track in a batch that the code cannot parse must not remove the other tracks.
    it "reports a bad track and keeps the good ones" do
      allow(GpxTrack).to receive(:new).and_invoke(
        ->(*) { raise GpxTrack::ParseError, "No track points found in GPX file" },
        ->(io, **opts) { GpxTrack.allocate.tap { |t| t.send(:initialize, io, **opts) } }
      )

      post "/course-maps", params: { gpx_files: [ gpx_upload("bad.gpx"), gpx_upload("good.gpx") ] }

      expect(library).to have_received(:stage).once
      expect(flash[:alert]).to include("bad.gpx")
      expect(flash[:notice]).to eq(I18n.t("admin.course_maps.flash.uploading", files: "2026 Ironman 70.3 Boise – Bike"))
    end
  end

  describe "GET /course-maps/status" do
    before { sign_in! }

    it "returns just the statuses" do
      allow(library).to receive(:statuses).and_return("morning_run_abc" => "processing")

      get "/course-maps/status"

      expect(response.parsed_body).to eq("morning_run_abc" => "processing")
    end

    # ⚠️ Rails must draw this above /course-maps/:id, or it reads the path as a track id.
    it "isn't mistaken for a track" do
      allow(library).to receive(:statuses).and_return({})

      get "/course-maps/status"

      expect(response).to have_http_status(:ok)
      expect(library).not_to have_received(:find)
    end
  end

  describe "GET /course-maps/:id" do
    before do
      sign_in!
      allow(library).to receive(:find).with("morning_run_abc").and_return(ready_track)
    end

    it "renders the settings form and the preview" do
      get "/course-maps/morning_run_abc"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('name="settings[padding_top]"', 'name="settings[padding_left]"',
        'name="settings[margin_bottom]"', 'name="settings[track_color]"',
        'name="settings[start_icon]"', 'name="settings[style_preset]"', 'name="settings[style_url]"')
      expect(response.body).to include("/course-maps/morning_run_abc/preview")
      expect(response.body).to include("/course-maps/morning_run_abc/download")
    end

    # A switch that is off submits nothing, thus the pair is what sends "off" to the server.
    it "pairs the marker-order switch with a hidden field" do
      get "/course-maps/morning_run_abc"

      expect(response.body).to include('<input type="hidden" name="settings[finish_on_top]" value="0">')
      expect(response.body).to include('<wa-switch name="settings[finish_on_top]" value="1"')
    end

    it "lets query-string settings override the stored ones, for the no-JS path" do
      get "/course-maps/morning_run_abc", params: { settings: { padding_top: "99" } }

      expect(response.body).to include('value="99"')
      expect(response.body).to include("settings%5Bpadding_top%5D=99")
    end

    describe "the zoom dialog" do
      it "makes the preview a trigger for a full-size dialog" do
        get "/course-maps/morning_run_abc"

        expect(response.body).to include('data-dialog="open map-preview-full"')
        expect(response.body).to include('<wa-dialog id="map-preview-full"')
      end

      # ⚠️ This is the same URL as the preview in the page, thus the dialog uses the copy in the
      # browser cache. A larger render here would be a second Mapbox request for the same map, and
      # Mapbox bills each request.
      it "reuses the preview's image rather than rendering again" do
        get "/course-maps/morning_run_abc"

        expect(response.body.scan(%r{src="/course-maps/morning_run_abc/preview[^"]*"}).uniq.length).to eq(1)
        expect(response.body.scan('data-map-preview-target="image"').length).to eq(2)
      end
    end

    it "sends you back when the track is gone" do
      allow(library).to receive(:find).with("nope").and_return(nil)

      get "/course-maps/nope"

      expect(response).to redirect_to("/course-maps")
      expect(flash[:alert]).to include(I18n.t("admin.course_maps.flash.gone"))
    end
  end

  describe "POST /course-maps/:id/reset" do
    it "gives the track its first settings again" do
      sign_in!
      allow(library).to receive(:find).with("morning_run_abc").and_return(ready_track)
      expect(library).to receive(:reset_settings).with("morning_run_abc")

      post "/course-maps/morning_run_abc/reset"

      expect(response).to redirect_to("/course-maps/morning_run_abc")
    end

    it "needs the owner session" do
      expect(library).not_to receive(:reset_settings)

      post "/course-maps/morning_run_abc/reset"

      expect(response).to redirect_to("/signin")
    end
  end

  describe "PATCH /course-maps/:id" do
    before { sign_in! }

    it "saves the settings" do
      allow(library).to receive(:update_settings).and_return(ready_track)

      patch "/course-maps/morning_run_abc", params: { settings: { padding_top: "80" } }

      expect(library).to have_received(:update_settings).with("morning_run_abc", hash_including("padding_top" => "80"))
      expect(response).to have_http_status(:no_content)
    end

    it "saves the settings from a POST with _method=patch, which the preview controller sends" do
      allow(library).to receive(:update_settings).and_return(ready_track)

      post "/course-maps/morning_run_abc", params: { _method: "patch", settings: { padding_top: "80" } }

      expect(library).to have_received(:update_settings).with("morning_run_abc", hash_including("padding_top" => "80"))
      expect(response).to have_http_status(:no_content)
    end

    it "404s a track that's gone" do
      allow(library).to receive(:update_settings).and_return(nil)

      patch "/course-maps/nope", params: { settings: { padding_top: "80" } }

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /course-maps/:id/preview and /download" do
    before do
      sign_in!
      allow(library).to receive(:find).with("morning_run_abc").and_return(ready_track)
      allow_any_instance_of(StaticMap).to receive(:render).and_return("PNGDATA")
    end

    it "streams the preview inline" do
      get "/course-maps/morning_run_abc/preview"

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("image/png")
      expect(response.body).to eq("PNGDATA")
      expect(response.headers["Content-Disposition"]).to start_with("inline")
    end

    it "offers the download as an attachment named after the track" do
      get "/course-maps/morning_run_abc/download"

      expect(response.headers["Content-Disposition"]).to include("attachment", "2026-morning-run.png")
    end

    # ⚠️ The Static Images URL has MAPBOX_SECRET_TOKEN in a query parameter. That is why these
    # actions proxy the render and do not send the browser to Mapbox.
    it "never puts the Mapbox token in the response" do
      get "/course-maps/morning_run_abc/preview"

      expect(response.body).not_to include("sk.test-token")
      expect(response.headers["Location"]).to be_nil
    end

    # The two actions give the same render, and only the disposition is different. The zoom dialog
    # shows the preview at the full width, and a smaller render would save nothing, because Mapbox
    # bills each request and not each pixel.
    it "renders both at the same size" do
      get "/course-maps/morning_run_abc/preview"
      inline = response.body

      get "/course-maps/morning_run_abc/download"

      expect(response.body).to eq(inline)
    end

    it "applies query-string settings, so the preview tracks the form" do
      expect(StaticMap).to receive(:new)
        .with(hash_including(settings: hash_including("padding_top" => "12"))).and_call_original

      get "/course-maps/morning_run_abc/preview", params: { settings: { padding_top: "12" } }
    end

    # A broken <img> is better than a redirect to an HTML page in a place for an image.
    it "answers with a status rather than a redirect when the track is gone" do
      allow(library).to receive(:find).with("nope").and_return(nil)

      get "/course-maps/nope/preview"

      expect(response).to have_http_status(:not_found)
    end

    it "refuses to render a track Mapbox hasn't published yet" do
      allow(library).to receive(:find).with("morning_run_abc").and_return(ready_track.merge("status" => "processing"))

      get "/course-maps/morning_run_abc/preview"

      expect(response).to have_http_status(:conflict)
    end

    it "reports a Mapbox failure as a bad gateway" do
      allow_any_instance_of(StaticMap).to receive(:render).and_raise(StaticMap::RenderError, "Tileset not found")

      get "/course-maps/morning_run_abc/preview"

      expect(response).to have_http_status(:bad_gateway)
    end

    # ⚠️ After the last attempt, StaticMap#get_with_retries raises the ORIGINAL transport exception
    # again and does not put it in a RenderError. Thus a rescue of RenderError alone let a Mapbox
    # timeout become a 500 that nothing caught. Bugsnag then reported a crash, and that 500 went
    # into the <img>. These actions exist to give a clean status there.
    it "reports a transport failure as a bad gateway too, not an unhandled 500" do
      [ Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNRESET, HTTParty::Error ].each do |error|
        allow_any_instance_of(StaticMap).to receive(:render).and_raise(error)

        get "/course-maps/morning_run_abc/preview"

        expect(response).to have_http_status(:bad_gateway), "expected #{error} to become a 502"
      end
    end
  end

  describe "DELETE /course-maps/:id" do
    before do
      sign_in!
      allow(library).to receive(:find).with("morning_run_abc").and_return(ready_track)
      allow(library).to receive(:delete).and_return(true)
    end

    it "removes it from Mapbox and from the library" do
      expect_any_instance_of(MapboxTileset).to receive(:destroy!).with("morning_run_abc")

      delete "/course-maps/morning_run_abc"

      expect(library).to have_received(:delete).with("morning_run_abc")
      expect(response).to have_http_status(:see_other)
      expect(flash[:notice]).to include("2026 Morning Run")
    end

    # A delete of the local record while the remote tileset stays would hide that tileset for all
    # time.
    it "keeps the record when Mapbox refuses" do
      allow_any_instance_of(MapboxTileset).to receive(:destroy!).and_raise("Mapbox failed to delete tileset: Forbidden")

      delete "/course-maps/morning_run_abc"

      expect(library).not_to have_received(:delete)
      # The page names the class of the error. The message of Mapbox goes to the log only.
      expect(flash[:alert]).to include("RuntimeError")
      expect(flash[:alert]).not_to include("Forbidden")
    end
  end

  describe "without an owner session" do
    it "redirects every page to the login screen" do
      [ "/course-maps", "/course-maps/morning_run_abc" ].each do |path|
        get path
        expect(response).to redirect_to("/signin")
      end
    end

    it "refuses to upload, render, or delete" do
      expect(library).not_to receive(:stage)
      expect(library).not_to receive(:delete)

      post "/course-maps", params: { gpx_files: [ gpx_upload ] }
      expect(response).to redirect_to("/signin")

      get "/course-maps/morning_run_abc/download"
      expect(response).to redirect_to("/signin")

      delete "/course-maps/morning_run_abc"
      expect(response).to redirect_to("/signin")
    end
  end
end
