require "rails_helper"

RSpec.describe "Admin Contentful uploads", type: :request do
  include_context "the admin UI"

  before do
    stub_env("CONTENTFUL_SPACE" => "space123", "CONTENTFUL_MANAGEMENT_TOKEN" => "cma-token")
  end

  def stage(file_name: "IMG_4821.jpg")
    StagedUpload.new.store(thumbnail: "\xFF\xD8\xFF\xE0jpeg".b, upload_id: "upload-1",
                           file_name: file_name, content_type: "image/jpeg", width: 2, height: 1)
  end

  describe "GET /contentful/uploads" do
    it "needs the owner session" do
      get "/contentful/uploads"

      expect(response).to redirect_to("/signin")
    end

    context "when the owner is signed in" do
      before { sign_in_as(email: owner_email) }

      it "renders the picker and the empty state" do
        get "/contentful/uploads"

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("wa-file-input")
        expect(response.body).to include(I18n.t("admin.contentful_uploads.index.empty"))
        expect(response.headers["Cache-Control"]).to include("no-store")
      end

      # The <template> renders the tile from the same partial that a stored tile uses, thus the
      # markup of a tile is in one place.
      it "renders the empty tile in a template, with the three field names" do
        get "/contentful/uploads"

        expect(response.body).to include("data-media-upload-target=\"fileTemplate\"")
        expect(response.body).to include('name="files[ids][]"')
        expect(response.body).to include('name="files[titles][]"')
        expect(response.body).to include('name="files[alts][]"')
      end

      it "says when there is no management token, and turns the picker off" do
        get "/contentful/uploads"
        picker = Nokogiri::HTML(response.body).at("wa-file-input")
        expect(picker["disabled"]).to be_nil

        stub_env("CONTENTFUL_MANAGEMENT_TOKEN" => nil)
        get "/contentful/uploads"

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("CONTENTFUL_MANAGEMENT_TOKEN")
        expect(Nokogiri::HTML(response.body).at("wa-file-input")["disabled"]).not_to be_nil
      end

      # ⚠️ The Generate control renders with an Anthropic key alone, as the two other Claude
      # features stay silent without one.
      it "renders the Generate control only with an Anthropic key" do
        stub_env("ANTHROPIC_API_KEY" => nil)
        get "/contentful/uploads"
        expect(response.body).not_to include(I18n.t("admin.contentful_uploads.file.generate_alt"))

        stub_env("ANTHROPIC_API_KEY" => "key")
        get "/contentful/uploads"
        expect(response.body).to include(I18n.t("admin.contentful_uploads.file.generate_alt"))
      end

      # ⚠️ The status poll loads the frame that holds its list. With the form in that frame, each
      # tile that the owner did not submit would go away.
      it "keeps the list in a frame, and the form out of it" do
        get "/contentful/uploads"
        page = Nokogiri::HTML(response.body)

        expect(page.at("turbo-frame#recent-uploads").text).to include(I18n.t("admin.contentful_uploads.index.empty"))
        expect(page.at("form.media-upload").ancestors("turbo-frame")).to be_empty
      end

      it "refuses a form whose files are a plain string" do
        post "/contentful/uploads", params: { files: "x" }

        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.no_files"))
      end

      it "lists a record with its status, and polls while one is processing" do
        UploadLibrary.new.stage(id: "a" * 32, title: "A photo", alt: "Words", file_name: "a.jpg")

        get "/contentful/uploads"

        expect(response.body).to include("A photo")
        expect(response.body).to include(I18n.t("admin.contentful_uploads.index.publishing"))
        expect(response.body).to include('data-controller="job-status"')
        expect(response.body).to include("data-job-status-state=\"processing\"")
      end

      # ⚠️ The job reads a record that is processing, thus its row has no button.
      it "offers a button only on a failed file" do
        library = UploadLibrary.new
        busy, done, lost, kept = %w[a b c d].map { |letter| letter * 32 }
        [ busy, done, lost, kept ].each { |id| library.stage(id: id, title: id, alt: "", file_name: "a.jpg") }
        library.update(done, "status" => "published", "published_at" => Time.now.utc.iso8601)
        library.update(lost, "status" => "failed")
        library.update(kept, "status" => "failed", "asset_id" => "asset-1")

        get "/contentful/uploads"

        forms = Nokogiri::HTML(response.body).css("#recent-uploads form").map { |form| [ form["action"], form.at("input[name='_method']")&.[]("value") ] }
        expect(forms).to contain_exactly([ "/contentful/uploads/#{lost}", "delete" ], [ "/contentful/uploads/#{kept}/retry", nil ])
      end

      # A button of the list and the poll load the page again, and the owner must not lose the scroll position.
      it "keeps the scroll position when the page loads itself again" do
        get "/contentful/uploads"

        expect(Nokogiri::HTML(response.body).at("head meta[name='turbo-refresh-scroll']")["content"]).to eq("preserve")
      end
    end
  end

  describe "POST /contentful/uploads" do
    it "needs the owner session" do
      post "/contentful/uploads", params: { files: { ids: [ stage ], titles: [ "A" ], alts: [ "B" ] } }

      expect(response).to redirect_to("/signin")
      expect(ContentfulAssetJob.jobs).to be_empty
    end

    context "when the owner is signed in" do
      before { sign_in_as(email: owner_email) }

      it "records each tile and adds one job for each" do
        first = stage(file_name: "one.jpg")
        second = stage(file_name: "two.jpg")

        post "/contentful/uploads", params: { files: { ids: [ first, second ],
                                                       titles: [ "First", "Second" ],
                                                       alts: [ "A dog.", "A cat." ] } }

        expect(response).to redirect_to("/contentful/uploads")
        expect(response).to have_http_status(:see_other)
        expect(ContentfulAssetJob).to have_enqueued_sidekiq_job(first)
        expect(ContentfulAssetJob).to have_enqueued_sidekiq_job(second)

        library = UploadLibrary.new
        expect(library.find(first)).to include("title" => "First", "alt" => "A dog.",
                                               "file_name" => "one.jpg", "status" => "processing")
        expect(library.find(second)["title"]).to eq("Second")
      end

      # ⚠️ The three arrays match by POSITION. A drop of the id alone would move each title and
      # each alt text after it by one.
      it "drops a whole triple whose id has the wrong shape" do
        good = stage

        post "/contentful/uploads", params: { files: { ids: [ "", good ],
                                                       titles: [ "Lost", "Kept" ],
                                                       alts: [ "Wrong words", "Right words" ] } }

        expect(ContentfulAssetJob.jobs.size).to eq(1)
        expect(UploadLibrary.new.find(good)).to include("title" => "Kept", "alt" => "Right words")
      end

      it "says which tiles expired, and still takes the rest" do
        good = stage

        post "/contentful/uploads", params: { files: { ids: [ "0" * 32, good ],
                                                       titles: [ "Gone", "Kept" ],
                                                       alts: [ "", "" ] } }

        expect(ContentfulAssetJob.jobs.size).to eq(1)
        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.expired", files: "Gone"))
        expect(flash[:notice]).to be_present
      end

      # ⚠️ `<<` binds before `||`. Without the parentheses, a blank title put nil in the list and
      # the message named nothing.
      it "names an expired tile by its id when it has no title" do
        post "/contentful/uploads", params: { files: { ids: [ "0" * 32 ], titles: [ " " ], alts: [ "" ] } }

        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.expired", files: "0" * 32))
      end

      # ⚠️ A browser can send the form a second time: a double click, or a form that the back
      # button restored. A second job would find no asset id and make a second asset.
      it "adds no second job for a tile that is already processing" do
        id = stage
        params = { files: { ids: [ id ], titles: [ "First" ], alts: [ "A dog." ] } }
        post "/contentful/uploads", params: params
        UploadLibrary.new.update(id, "asset_id" => "asset-1")

        post "/contentful/uploads", params: params

        expect(response).to redirect_to("/contentful/uploads")
        expect(ContentfulAssetJob.jobs.size).to eq(1)
        expect(UploadLibrary.new.find(id)["asset_id"]).to eq("asset-1")
        expect(flash[:alert]).to be_nil
      end

      it "adds no second job for a tile that is already published" do
        id = stage
        UploadLibrary.new.stage(id: id, title: "First", alt: "", file_name: "IMG_4821.jpg")
        UploadLibrary.new.update(id, "status" => "published", "asset_id" => "asset-1")

        post "/contentful/uploads", params: { files: { ids: [ id ], titles: [ "First" ], alts: [ "" ] } }

        expect(ContentfulAssetJob.jobs).to be_empty
        expect(UploadLibrary.new.find(id)).to include("status" => "published", "asset_id" => "asset-1")
      end

      # A failed record can go again. It keeps the asset that an earlier job made.
      it "takes a failed tile again and keeps its asset id" do
        id = stage
        UploadLibrary.new.stage(id: id, title: "First", alt: "", file_name: "IMG_4821.jpg")
        UploadLibrary.new.update(id, "status" => "failed", "asset_id" => "asset-1", "error" => "boom")

        post "/contentful/uploads", params: { files: { ids: [ id ], titles: [ "First" ], alts: [ "" ] } }

        expect(ContentfulAssetJob).to have_enqueued_sidekiq_job(id)
        expect(UploadLibrary.new.find(id)).to include("status" => "processing", "asset_id" => "asset-1",
                                                      "error" => nil)
      end

      it "uses the file name when the owner emptied the title" do
        id = stage(file_name: "IMG_4821.jpg")

        post "/contentful/uploads", params: { files: { ids: [ id ], titles: [ "  " ], alts: [ "" ] } }

        expect(UploadLibrary.new.find(id)["title"]).to eq("IMG_4821")
      end

      it "refuses a submit with no tile" do
        post "/contentful/uploads", params: { files: { ids: [], titles: [], alts: [] } }

        expect(response).to redirect_to("/contentful/uploads")
        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.no_files"))
        expect(ContentfulAssetJob.jobs).to be_empty
      end

      it "refuses a submit with more tiles than the limit" do
        ids = Array.new(Admin::ContentfulUploadsController::MAX_FILES + 1) { SecureRandom.hex(16) }

        post "/contentful/uploads", params: { files: { ids: ids, titles: ids, alts: ids } }

        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.too_many",
                                           count: Admin::ContentfulUploadsController::MAX_FILES))
        expect(ContentfulAssetJob.jobs).to be_empty
      end

      it "refuses a submit with no management token" do
        stub_env("CONTENTFUL_MANAGEMENT_TOKEN" => nil)

        post "/contentful/uploads", params: { files: { ids: [ stage ], titles: [ "A" ], alts: [ "B" ] } }

        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.unconfigured"))
        expect(ContentfulAssetJob.jobs).to be_empty
      end
    end
  end

  describe "DELETE /contentful/uploads/:id" do
    let(:id) { "a" * 32 }

    before { UploadLibrary.new.stage(id: id, title: "A photo", alt: "", file_name: "a.jpg") }

    it "needs the owner session" do
      UploadLibrary.new.update(id, "status" => "published")

      delete "/contentful/uploads/#{id}"

      expect(response).to redirect_to("/signin")
      expect(UploadLibrary.new.find(id)).to be_present
    end

    context "when the owner is signed in" do
      before { sign_in_as(email: owner_email) }

      it "takes a published record off the list" do
        UploadLibrary.new.update(id, "status" => "published")

        delete "/contentful/uploads/#{id}"

        expect(response).to redirect_to("/contentful/uploads")
        expect(response).to have_http_status(:see_other)
        expect(UploadLibrary.new.find(id)).to be_nil
      end

      it "takes a failed record off the list" do
        UploadLibrary.new.update(id, "status" => "failed", "error" => "nope")

        delete "/contentful/uploads/#{id}"

        expect(UploadLibrary.new.find(id)).to be_nil
      end

      # ⚠️ The job reads this record. A removal while it is processing would stop the publish.
      it "refuses a record that is still processing" do
        delete "/contentful/uploads/#{id}"

        expect(response).to redirect_to("/contentful/uploads")
        expect(flash[:alert]).to eq(I18n.t("admin.contentful_uploads.flash.still_processing", title: "A photo"))
        expect(UploadLibrary.new.find(id)).to be_present
      end

      # A double click sends the second request after the first one removed the record.
      it "goes back to the list with no message for a record that is gone" do
        delete "/contentful/uploads/#{'b' * 32}"

        expect(response).to redirect_to("/contentful/uploads")
        expect(flash[:alert]).to be_nil
      end
    end
  end

  describe "POST /contentful/uploads/:id/retry" do
    let(:library) { UploadLibrary.new }
    let(:id) { "a" * 32 }

    before { library.stage(id: id, title: "A photo", alt: "", file_name: "a.jpg") }

    it "needs the owner session" do
      library.update(id, "status" => "failed", "asset_id" => "asset-1")

      post "/contentful/uploads/#{id}/retry"

      expect(response).to redirect_to("/signin")
      expect(ContentfulAssetJob.jobs).to be_empty
    end

    context "when the owner is signed in" do
      before { sign_in_as(email: owner_email) }

      it "starts the job of a failed file again" do
        library.update(id, "status" => "failed", "error" => "nope", "asset_id" => "asset-1")

        post "/contentful/uploads/#{id}/retry"

        expect(ContentfulAssetJob).to have_enqueued_sidekiq_job(id)
        expect(library.find(id)).to include("status" => "processing", "error" => nil)
      end

      it "starts no job for a file that is not failed, or that has nothing to publish" do
        post "/contentful/uploads/#{id}/retry"
        library.update(id, "status" => "failed")
        post "/contentful/uploads/#{id}/retry"

        expect(ContentfulAssetJob.jobs).to be_empty
        expect(library.find(id)["status"]).to eq("failed")
      end
    end
  end

  describe "GET /contentful/uploads/:id/thumbnail" do
    it "needs the owner session" do
      get "/contentful/uploads/#{"a" * 32}/thumbnail"

      expect(response).to redirect_to("/signin")
    end

    it "gives the picture, and a 404 without one" do
      sign_in_as(email: owner_email)
      allow_any_instance_of(UploadThumbnail).to receive(:fetch).and_return("jpeg".b)

      get "/contentful/uploads/#{"a" * 32}/thumbnail"
      expect(response.media_type).to eq("image/jpeg")
      expect(response.headers["Cache-Control"]).to include("no-store")

      allow_any_instance_of(UploadThumbnail).to receive(:fetch).and_return(nil)
      get "/contentful/uploads/#{"a" * 32}/thumbnail"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /contentful/uploads/status" do
    it "needs the owner session" do
      get "/contentful/uploads/status"

      expect(response).to redirect_to("/signin")
    end

    context "when the owner is signed in" do
      before { sign_in_as(email: owner_email) }

      # It answers the statuses and not the records: the page reads this each few seconds.
      it "answers the status of each record" do
        library = UploadLibrary.new
        library.stage(id: "a" * 32, title: "One", alt: "", file_name: "a.jpg")
        library.stage(id: "b" * 32, title: "Two", alt: "", file_name: "b.jpg")
        library.update("b" * 32, "status" => "published")

        get "/contentful/uploads/status", headers: { "Accept" => "application/json" }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("a" * 32 => "processing", "b" * 32 => "published")
      end
    end
  end
end
