require "rails_helper"

RSpec.describe "Admin republish", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  include_context "the admin UI"
  let(:quarantine) { instance_double(SpamQuarantine, count: 0, next_expiry: nil) }

  before do
    allow(SpamQuarantine).to receive(:new).and_return(quarantine)
    # The lock is free unless an example says that it is not.
    allow($redis).to receive(:set).and_return(true)
  end

  def sign_in!
    sign_in_as(email: owner_email)
  end

  # The words that the form puts in a toast.
  def message
    response.parsed_body["message"]
  end

  describe "the form in the nav" do
    before { sign_in! }

    it "renders once, hidden, on every admin page" do
      allow(quarantine).to receive(:all).and_return([])

      get "/spam"

      forms = response.body.scan(%r{<form[^>]*action="/republish"[^>]*>})
      expect(forms.length).to eq(1)
      expect(forms.first).to include('hidden="hidden"')
      # ⚠️ The submit is a fetch, thus the page stays.
      expect(forms.first).to include(ERB::Util.html_escape("submit->republish#submit"))
      # One control, and no radio group: a delay of zero is "now".
      expect(response.body).to include('<wa-number-input name="minutes"')
      expect(response.body).not_to include("<wa-radio")
      # wa-button renders its own button in a shadow root, thus no code here has a native one.
      expect(response.body).not_to include("<button")
    end

    it "shows when the site was published" do
      travel_to(Time.utc(2026, 12, 31, 18, 6)) do
        allow(SiteBuildJob).to receive(:published_at).and_return(Time.now)
        stub_env("TIME_ZONE" => "America/Denver")

        get "/"
      end

      expect(response.body).to include(I18n.t("admin.site_status.published_today", time: "11:06 AM"))
    end

    it "hides the status line when it knows no time" do
      get "/"

      expect(response.body).to match(/<p\b[^>]*class="site-status__text"[^>]*hidden/)
    end
  end

  # The menu of the scheduled republish on the Home page.
  describe "the actions of the Home page" do
    before { sign_in! }

    it "starts the scheduled republish now" do
      allow(SiteBuildJob).to receive(:cancel_scheduled).and_return(true)

      expect { post "/republish/now" }.to change(SiteBuildJob.jobs, :size).by(1)

      expect(response).to redirect_to("/")
      expect(flash[:notice]).to eq(I18n.t("admin.republish.toast.now_canceled"))
    end

    it "cancels it, and says so when it is gone" do
      allow(SiteBuildJob).to receive(:cancel_scheduled).and_return(true, false)

      delete "/republish"
      expect(response).to redirect_to("/")
      expect(flash[:notice]).to eq(I18n.t("admin.republish.toast.canceled"))

      delete "/republish"
      expect(flash[:alert]).to eq(I18n.t("admin.republish.toast.gone"))
    end
  end

  describe "POST /republish" do
    before { sign_in! }

    # ⚠️ The form posts with fetch and the page stays. Thus the answer is JSON and there
    # is no redirect and no flash: a flash would appear at the next navigation of that page.
    it "builds now for a delay of zero, and takes the shared lock" do
      expect($redis).to receive(:set).with("build:trigger_lock", "1", nx: true, ex: 60).and_return(true)

      post "/republish", params: { minutes: "0" }

      expect(SiteBuildJob).to have_enqueued_sidekiq_job("admin-republish")
      expect(SiteBuildJob.jobs.first["at"]).to be_nil
      expect(response).to have_http_status(:ok)
      expect(message).to eq(I18n.t("admin.republish.toast.now"))
    end

    it "answers with JSON and never a redirect, thus the page stays" do
      post "/republish", params: { minutes: "0" }, headers: { "HTTP_REFERER" => "http://www.example.com/spam" }

      expect(response.media_type).to eq("application/json")
      expect(response).not_to have_http_status(:redirect)
      expect(flash).to be_empty
    end

    it "queues nothing while another build holds the lock" do
      allow($redis).to receive(:set).and_return(false)

      post "/republish", params: { minutes: "0" }

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.already_started", count: SiteBuildJob::TRIGGER_LOCK_TTL.to_i))
    end

    # ⚠️ The lock comes first. In the other order, a click inside the window of the lock would
    # cancel the scheduled build and start nothing.
    it "keeps the scheduled build when the lock refuses an immediate one" do
      allow($redis).to receive(:set).and_return(false)
      expect(SiteBuildJob).not_to receive(:cancel_scheduled)

      post "/republish", params: { minutes: "0" }
    end

    it "schedules a build after the number of minutes the owner picked" do
      travel_to Time.utc(2026, 8, 24, 12, 0, 0) do
        post "/republish", params: { minutes: "15" }
      end

      expect(SiteBuildJob).to have_enqueued_sidekiq_job("admin-republish").at(Time.utc(2026, 8, 24, 12, 15, 0))
      expect(message).to eq(I18n.t("admin.republish.toast.scheduled", count: 15))
    end

    it "says one minute in the singular" do
      post "/republish", params: { minutes: "1" }

      expect(message).to eq(I18n.t("admin.republish.toast.scheduled", count: 1))
    end

    it "says that it replaced the build that was scheduled" do
      allow(SiteBuildJob).to receive(:schedule_in).and_return(true)

      post "/republish", params: { minutes: "10" }

      expect(message).to eq(I18n.t("admin.republish.toast.rescheduled", count: 10))
    end

    it "says that an immediate build cancelled the one that was scheduled" do
      allow(SiteBuildJob).to receive(:cancel_scheduled).and_return(true)

      post "/republish", params: { minutes: "0" }

      expect(message).to eq(I18n.t("admin.republish.toast.now_canceled"))
    end

    it "refuses a number of minutes above the maximum" do
      post "/republish", params: { minutes: "61" }

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.out_of_range", min: Admin::RepublishController::MIN_MINUTES, max: Admin::RepublishController::MAX_MINUTES))
    end

    it "refuses a negative number" do
      post "/republish", params: { minutes: "-1" }

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.out_of_range", min: Admin::RepublishController::MIN_MINUTES, max: Admin::RepublishController::MAX_MINUTES))
    end

    # ⚠️ `to_i` reads "5.9" as 5 and "soon" as 0, and 0 starts a build.
    it "refuses a value that is not a whole number" do
      post "/republish", params: { minutes: "5.9" }

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.out_of_range", min: Admin::RepublishController::MIN_MINUTES, max: Admin::RepublishController::MAX_MINUTES))
    end

    it "refuses a value that is not a number" do
      post "/republish", params: { minutes: "soon" }

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.out_of_range", min: Admin::RepublishController::MIN_MINUTES, max: Admin::RepublishController::MAX_MINUTES))
    end

    it "refuses a value that is absent" do
      post "/republish", params: {}

      expect(SiteBuildJob.jobs).to be_empty
      expect(response).to have_http_status(:unprocessable_content)
      expect(message).to eq(I18n.t("admin.republish.toast.out_of_range", min: Admin::RepublishController::MIN_MINUTES, max: Admin::RepublishController::MAX_MINUTES))
    end
  end

  describe "without an owner session" do
    it "refuses to start a build" do
      post "/republish", params: { minutes: "0" }

      expect(response).to redirect_to("/signin")
      expect(SiteBuildJob.jobs).to be_empty
    end
  end
end
