require "rails_helper"

RSpec.describe "Admin spam quarantine", type: :request do
  include_context "the admin UI"
  let(:quarantine) { instance_double(SpamQuarantine) }

  let(:message) do
    {
      "id" => "abc123",
      "name" => "Ivan Petrov",
      "email" => "ivan@example.ru",
      "message" => "Your website is not ranking on Google.",
      "context" => { "ip" => "203.0.113.7", "port" => "54321", "network" => "Rostelecom", "user_agent" => "Mozilla/5.0",
                     "city" => "Moscow", "country" => "RU" },
      "received_at" => "2026-08-12T14:03:00Z"
    }
  end

  before do
    allow(SpamQuarantine).to receive(:new).and_return(quarantine)
    # Each admin page renders the nav, and the nav needs the count for the badge.
    allow(quarantine).to receive(:count).and_return(0)
  end

  def sign_in!
    sign_in_as(email: owner_email)
  end

  describe "GET /spam" do
    before { sign_in! }

    context "with a quarantined message" do
      before { allow(quarantine).to receive(:all).and_return([ message ]) }

      it "renders every field the notification email carries" do
        get "/spam"

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Ivan Petrov")
        expect(response.body).to include("ivan@example.ru")
        expect(response.body).to include("Your website is not ranking on Google.")
        expect(response.body).to include("Moscow, RU")
        expect(response.body).to include("203.0.113.7")
        expect(response.body).to include(I18n.t("admin.spam.index.port"), "54321")
        expect(response.body).to include(I18n.t("admin.spam.index.network"), "Rostelecom")
        expect(response.body).to include("Mozilla/5.0")
        expect(response.body).to include(SubmissionTime.format("2026-08-12T14:03:00Z"))
      end

      it "offers both actions as Web Awesome buttons in real forms" do
        get "/spam"

        expect(response.body).to match(%r{<form[^>]*action="/spam/abc123/not-spam"}m)
        expect(response.body).to match(%r{<form[^>]*action="/spam/abc123"}m)
        expect(response.body).to include('name="_method" value="delete"')
        expect(response.body).to include("<wa-button type=\"submit\"")
        # A plain <button> means that a button_to came back into the code. wa-button renders its own
        # button in a shadow root.
        expect(response.body).not_to include("<button")
      end

      it "puts Delete forever behind a confirmation dialog" do
        get "/spam"

        expect(response.body).to include('<wa-dialog id="spam-delete-abc123"')
        expect(response.body).to include('data-dialog="open spam-delete-abc123"')
        expect(response.body).to include('data-dialog="close"')
      end

      it "renders icons rather than escaping them into the page" do
        get "/spam"

        expect(response.body).to match(/<svg [^>]*class="stub-icon"/)
        expect(response.body).not_to include("&lt;svg")
      end

      it "labels an entry with no reason as an Akismet mark" do
        get "/spam"

        expect(response.body).to include(I18n.t("admin.spam.index.reason.akismet"))
        expect(response.body).to include(I18n.t("admin.spam.index.release.akismet"))
        expect(response.body).not_to include(I18n.t("admin.spam.index.reason.abusive"))
      end
    end

    it "labels a message that the abuse check marked" do
      allow(quarantine).to receive(:all).and_return([ message.merge("reason" => SpamQuarantine::ABUSIVE) ])

      get "/spam"

      expect(response.body).to include(I18n.t("admin.spam.index.reason.abusive"))
      expect(response.body).to include(I18n.t("admin.spam.index.release.abusive"))
      expect(response.body).not_to include(I18n.t("admin.spam.index.release.akismet"))
    end

    it "opens the first message, and links each one" do
      allow(quarantine).to receive(:all).and_return([ message, message.merge("id" => "def456", "name" => "Second", "message" => "Two") ])

      get "/spam"

      page = Nokogiri::HTML(response.body)
      expect(page.css(".spam__link").map { |link| link["href"] }).to eq([ "/spam/abc123", "/spam/def456" ])
      expect(page.css(".spam__link[aria-current]").map { |link| link["href"] }).to eq([ "/spam/abc123" ])
      expect(page.at("#spam-sender").text).to eq("Ivan Petrov")
      expect(page.at(".spam--reading")).to be_nil
    end

    # ⚠️ These fields are the only input from an attacker that this app renders as HTML with no
    # change.
    it "escapes a message that tries to inject markup" do
      allow(quarantine).to receive(:all).and_return([
        message.merge("name" => "<script>alert(1)</script>", "message" => "<img src=x onerror=alert(2)>")
      ])

      get "/spam"

      expect(response.body).not_to include("<script>alert(1)</script>")
      expect(response.body).not_to include("<img src=x onerror=alert(2)>")
      expect(response.body).to include("&lt;script&gt;alert(1)&lt;/script&gt;")
      expect(response.body).to include("&lt;img src=x onerror=alert(2)&gt;")
    end

    it "says so when the queue is empty" do
      allow(quarantine).to receive(:all).and_return([])

      get "/spam"

      expect(response.body).to include(I18n.t("admin.spam.index.empty_title"))
      # The layout always holds the Republish form, thus this looks for a delete confirmation.
      expect(response.body).not_to include('id="spam-delete-')
    end

    it "never lets an admin page be stored" do
      allow(quarantine).to receive(:all).and_return([])
      get "/spam"

      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
      expect(response.headers["CDN-Cache-Control"]).to be_nil
    end
  end

  describe "GET /spam/:id" do
    before { sign_in! }

    it "opens that message, and a phone shows it without the list" do
      allow(quarantine).to receive(:all).and_return([ message, message.merge("id" => "def456", "name" => "Second") ])

      get "/spam/def456"

      page = Nokogiri::HTML(response.body)
      expect(page.at("#spam-sender").text).to eq("Second")
      expect(page.at(".spam--reading")).to be_present
      expect(page.at("form[action='/spam/def456/not-spam']")).to be_present
    end

    it "goes back to the list when the message is gone" do
      allow(quarantine).to receive(:all).and_return([ message ])

      get "/spam/nope"

      expect(response).to redirect_to("/spam")
      expect(flash[:alert]).to eq(I18n.t("admin.spam.flash.gone"))
    end
  end

  describe "POST /spam/:id/not-spam" do
    before { sign_in! }

    it "releases the message back into the delivery pipeline" do
      allow(quarantine).to receive(:take).with("abc123").and_return(message)

      post "/spam/abc123/not-spam"

      expect(ContactMailJob).to have_enqueued_sidekiq_job(
        "Ivan Petrov",
        "ivan@example.ru",
        "Your website is not ranking on Google.",
        # The first submission time goes with the message, thus the email does not give the time of
        # the release.
        hash_including("ip" => "203.0.113.7", "received_at" => "2026-08-12T14:03:00Z"),
        true
      )
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to("/spam")
      expect(flash[:notice]).to eq(I18n.t("admin.spam.flash.released"))
    end

    # An entry with no reason is an Akismet mark.
    it "reports an Akismet mark as a false positive in its own job" do
      allow(quarantine).to receive(:take).with("abc123").and_return(message)

      post "/spam/abc123/not-spam"

      expect(ContactHamJob).to have_enqueued_sidekiq_job(
        "Ivan Petrov", "ivan@example.ru", "Your website is not ranking on Google.", message["context"]
      )
    end

    it "sends no ham report for a message that the abuse check marked" do
      allow(quarantine).to receive(:take).with("abc123").and_return(message.merge("reason" => SpamQuarantine::ABUSIVE))

      post "/spam/abc123/not-spam"

      expect(ContactHamJob.jobs).to be_empty
      expect(ContactMailJob.jobs.size).to eq(1)
    end

    # ⚠️ The take removed the message before the enqueue. A Redis timeout there must not make the
    # message go away.
    it "puts the message back when the enqueue fails" do
      allow(quarantine).to receive(:take).with("abc123").and_return(message)
      allow(ContactMailJob).to receive(:perform_async).and_raise(RedisClient::ReadTimeoutError)
      expect(quarantine).to receive(:restore).with(message)

      expect { post "/spam/abc123/not-spam" }.to raise_error(RedisClient::ReadTimeoutError)
      expect(ContactHamJob.jobs).to be_empty
    end

    # A rack-timeout error is not a StandardError, thus a `rescue` would not see it.
    it "puts the message back when the request times out during the enqueue" do
      timeout = Class.new(Exception)
      allow(quarantine).to receive(:take).with("abc123").and_return(message)
      allow(ContactMailJob).to receive(:perform_async).and_raise(timeout)
      expect(quarantine).to receive(:restore).with(message)

      expect { post "/spam/abc123/not-spam" }.to raise_error(timeout)
    end

    it "does not put back a message that it enqueued" do
      allow(quarantine).to receive(:take).with("abc123").and_return(message)
      expect(quarantine).not_to receive(:restore)

      post "/spam/abc123/not-spam"

      expect(ContactMailJob.jobs.size).to eq(1)
    end

    # ⚠️ SpamQuarantine#take reads and deletes in one step, thus two submissions cannot send the
    # email two times.
    it "does nothing when the message is already gone" do
      allow(quarantine).to receive(:take).with("abc123").and_return(nil)

      post "/spam/abc123/not-spam"

      expect(ContactMailJob.jobs).to be_empty
      expect(response).to have_http_status(:see_other)
      expect(flash[:alert]).to eq(I18n.t("admin.spam.flash.gone"))
    end
  end

  describe "DELETE /spam/:id" do
    before { sign_in! }

    it "deletes the message without delivering it" do
      expect(quarantine).to receive(:delete).with("abc123")

      delete "/spam/abc123"

      expect(ContactMailJob.jobs).to be_empty
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to("/spam")
      expect(flash[:notice]).to eq(I18n.t("admin.spam.flash.deleted"))
    end
  end

  describe "without an owner session" do
    it "redirects the page to the sign-in screen" do
      get "/spam"
      expect(response).to redirect_to("/signin")
    end

    it "refuses to show one message" do
      get "/spam/abc123"
      expect(response).to redirect_to("/signin")
    end

    it "refuses to release a message" do
      expect(quarantine).not_to receive(:take)

      post "/spam/abc123/not-spam"

      expect(response).to redirect_to("/signin")
      expect(ContactMailJob.jobs).to be_empty
    end

    it "refuses to delete a message" do
      expect(quarantine).not_to receive(:delete)

      delete "/spam/abc123"

      expect(response).to redirect_to("/signin")
    end
  end
end
