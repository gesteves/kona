require "rails_helper"

RSpec.describe "Admin connected apps", type: :request do
  include_context "the admin UI"

  def sign_in!
    sign_in_as(email: owner_email)
  end

  describe "GET /connected-apps" do
    before { sign_in! }

    # ⚠️ A card whose integration cannot operate is not on the page at all. It offers no action,
    # thus a card for it is a row that a person can do nothing about.
    context "when Whoop is not configured" do
      before { allow_any_instance_of(Whoop).to receive(:configured?).and_return(false) }

      it "leaves the card off the page" do
        get "/connected-apps"

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include(I18n.t("admin.networks.whoop"))
        expect(response.body).not_to include("/whoop/auth")
      end

      # Bluesky, Mastodon, and TrainerRoad need no configuration, thus the page is never empty.
      it "still renders the cards that need no configuration" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.networks.bluesky"))
        expect(response.body).to include(I18n.t("admin.networks.mastodon"))
        expect(response.body).to include(I18n.t("admin.networks.trainer_road"))
      end
    end

    context "when Whoop is configured but nothing is attached" do
      before do
        allow_any_instance_of(Whoop).to receive(:configured?).and_return(true)
        allow_any_instance_of(Whoop).to receive(:connected?).and_return(false)
      end

      it "offers a Connect link that opts out of Turbo" do
        get "/connected-apps"

        expect(response.body).to include("/whoop/auth")
        # ⚠️ /whoop/auth is same-origin, but it gives a 302 to Whoop, and Turbo Drive cannot
        # follow that.
        expect(response.body).to include('data-turbo="false"')
      end
    end

    context "when Whoop is connected" do
      before do
        allow_any_instance_of(Whoop).to receive(:configured?).and_return(true)
        allow_any_instance_of(Whoop).to receive(:connected?).and_return(true)
        allow_any_instance_of(Whoop).to receive(:refresh_error).and_return(nil)
      end

      it "offers Disconnect instead of Connect" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect"))
        expect(response.body).not_to include("/whoop/auth")
      end

      # ⚠️ The stored credentials are the only copy. The button opens a dialog, and the form that
      # deletes is inside that dialog, as on the Spam page.
      it "asks before it disconnects" do
        get "/connected-apps"

        expect(response.body).to include('data-dialog="open disconnect-connected-apps-whoop"')
        expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect_title", app: "Whoop"))
        expect(response.body).to match(%r{<wa-dialog id="disconnect-connected-apps-whoop".*<form[^>]*action="/connected-apps/whoop"}m)
      end

      it "names the connected athlete" do
        allow_any_instance_of(Whoop).to receive(:account_email).and_return("athlete@example.com")

        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.account.whoop", account: "athlete@example.com"))
      end

      # The label arrives with the next scheduled refresh for a connection that this app made
      # before it stored one. Until then the row still has its Disconnect button.
      it "says what Whoop does with no label stored yet" do
        allow_any_instance_of(Whoop).to receive(:account_email).and_return(nil)

        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.summary.whoop"))
        expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect"))
      end

      # ⚠️ Use a Web Awesome component in place of a native element. A plain <button> means that a
      # `button_to` came back into the code: wa-button renders its own button in a shadow root.
      it "renders Disconnect as a Web Awesome button in a real form" do
        get "/connected-apps"

        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/whoop"}m)
        expect(response.body).to include('name="_method" value="delete"')
        expect(response.body).to include("<wa-button type=\"submit\"")
        expect(response.body).not_to include("<button")
      end
    end

    # ⚠️ Whoop keeps its tokens in Redis after it refuses them, thus connected? cannot see the
    # difference between this state and the state above. Without the record of the failure, the page
    # shows a green badge while the widget and the Intervals.icu sync do not work.
    context "when Whoop is connected but its refresh token has been rejected" do
      before do
        allow_any_instance_of(Whoop).to receive(:configured?).and_return(true)
        allow_any_instance_of(Whoop).to receive(:connected?).and_return(true)
        allow_any_instance_of(Whoop).to receive(:refresh_error)
          .and_return(code: 401, at: "2026-08-18T22:00:00Z")
      end

      it "flags it and says what went wrong" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect_title", app: I18n.t("admin.networks.whoop")))
        expect(response.body).to include(I18n.t("admin.connected_apps.whoop.consequence"))
        expect(response.body).to include("401")
        expect(response.body).to include("August 18, 2026")
      end

      it "offers Reconnect alongside Disconnect, so the fix doesn't need a disconnect first" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect"))
        expect(response.body).to include("/whoop/auth")
        expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect"))
      end
    end

    it "puts an app that does not work above the lists, and not in them" do
      allow_any_instance_of(Whoop).to receive_messages(configured?: true, connected?: true,
                                                       refresh_error: { code: 401, at: "2026-08-18T22:00:00Z" })

      get "/connected-apps"

      page = Nokogiri::HTML(response.body)
      expect(page.css(".app-alert__title").map(&:text)).to eq([ I18n.t("admin.connected_apps.show.reconnect_title", app: I18n.t("admin.networks.whoop")) ])
      expect(page.css(".app__name").map(&:text)).not_to include(I18n.t("admin.networks.whoop"))
    end

    it "never lets an admin page be stored" do
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
      get "/connected-apps"

      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["CDN-Cache-Control"]).to be_nil
    end
  end

  describe "the Bluesky card" do
    before do
      sign_in!
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
    end

    it "has the credentials form when nothing is attached" do
      get "/connected-apps"

      expect(response.body).to include(I18n.t("admin.networks.bluesky"))
      expect(Nokogiri::HTML(response.body).at("#connect-bluesky[hidden] form[action='/connected-apps/bluesky']")).to be_present
    end

    context "when credentials are stored" do
      before { BlueskyCredentials.store(handle: "me.bsky.social", app_password: "abcd-efgh") }

      it "reports it as connected and offers Disconnect" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.account.bluesky", account: "@me.bsky.social"))
        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/bluesky"}m)
        expect(response.body).to include('name="_method" value="delete"')
      end

      it "never renders the stored password" do
        get "/connected-apps"

        expect(response.body).not_to include("abcd-efgh")
      end
    end
  end

  describe "the Mastodon card" do
    before do
      sign_in!
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
    end

    it "has the instance form when no account is attached" do
      get "/connected-apps"

      expect(response.body).to include(I18n.t("admin.networks.mastodon"))
      expect(Nokogiri::HTML(response.body).at("#connect-mastodon[hidden] form[action='/connected-apps/mastodon']")["data-turbo"]).to eq("false")
    end

    context "when an account is connected" do
      before do
        MastodonCredentials.store_client(
          instance: "mastodon.social", client_id: "id", client_secret: "secret",
          redirect_uri: "http://www.example.com/connected-apps/mastodon/callback"
        )
        MastodonCredentials.store_token(access_token: "tok-en", handle: "@me@mastodon.social")
      end

      it "names the account and offers Disconnect" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.account.mastodon", account: "@me@mastodon.social"))
        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/mastodon"}m)
        expect(response.body).to include('name="_method" value="delete"')
      end

      it "never renders the stored token" do
        get "/connected-apps"

        expect(response.body).not_to include("tok-en")
      end
    end
  end

  describe "the TrainerRoad card" do
    before do
      sign_in!
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
    end

    it "has the calendar form when no feed is connected" do
      get "/connected-apps"

      expect(response.body).to include(I18n.t("admin.networks.trainer_road"))
      expect(Nokogiri::HTML(response.body).at("#connect-trainer-road[hidden] form[action='/connected-apps/trainerroad']")).to be_present
    end

    context "when a feed is connected" do
      before do
        TrainerRoadCredentials.store(
          calendar_url: "https://www.trainerroad.com/app/calendar/00000000-0000-4000-8000-000000000000"
        )
      end

      # A calendar feed has no account, thus the row says what the app does.
      it "reports it as connected and offers Disconnect" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.summary.trainer_road"))
        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/trainerroad"}m)
        expect(response.body).to include('name="_method" value="delete"')
      end

      # ⚠️ The GUID at the end of the URL is the credential.
      it "never renders the stored URL" do
        get "/connected-apps"

        expect(response.body).not_to include("00000000-0000-4000-8000-000000000000")
      end
    end
  end

  describe "the Strava card" do
    before do
      sign_in!
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
      stub_env("STRAVA_CLIENT_ID" => "client-id", "STRAVA_CLIENT_SECRET" => "client-secret")
    end

    it "offers the authorize link when no athlete is connected" do
      get "/connected-apps"

      expect(response.body).to include(I18n.t("admin.networks.strava"))
      expect(response.body).to include("/connected-apps/strava/authorize")
    end

    it "leaves the card off the page without the Strava app credentials" do
      stub_env("STRAVA_CLIENT_ID" => nil)

      get "/connected-apps"

      expect(response.body).not_to include("/connected-apps/strava/authorize")
    end

    context "when an athlete is connected" do
      before do
        StravaCredentials.store_athlete(
          athlete_id: 42, athlete_name: "Jane Doe",
          access_token: "an-access-token", refresh_token: "a-refresh-token", expires_at: 6.hours.from_now.to_i
        )
      end

      it "names the athlete, offers Disconnect, and never renders a token" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.account.strava", account: "Jane Doe"))
        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/strava"}m)
        expect(response.body).not_to include("an-access-token")
        expect(response.body).not_to include("a-refresh-token")
      end

      it "says that a refused refresh needs attention" do
        StravaCredentials.record_refresh_error(401)

        get "/connected-apps"

        expect(response.body).to include(ERB::Util.html_escape(I18n.t("admin.connected_apps.strava.consequence")))
      end
    end
  end

  describe "the Instagram card" do
    before { sign_in! }

    it "is on the page only with the Meta app credentials" do
      stub_env("INSTAGRAM_APP_ID" => nil, "INSTAGRAM_APP_SECRET" => nil)
      get "/connected-apps"
      expect(response.body).not_to include("/connected-apps/instagram")

      stub_env("INSTAGRAM_APP_ID" => "app-id", "INSTAGRAM_APP_SECRET" => "app-secret")
      get "/connected-apps"
      expect(response.body).to include(I18n.t("admin.connected_apps.summary.instagram"), "/connected-apps/instagram/authorize")
    end

    it "says so when the token expired" do
      stub_env("INSTAGRAM_APP_ID" => "app-id", "INSTAGRAM_APP_SECRET" => "app-secret")
      InstagramCredentials.store_account(access_token: "a-token", expires_in: 60, user_id: "1", username: "me")
      $redis.hset(InstagramCredentials::REDIS_KEY, "expires_at", Time.utc(2026, 8, 20, 12).iso8601)
      get "/connected-apps"

      expect(response.body).to include("#{t_before("admin.connected_apps.instagram.expired_on", :date)}August 20, 2026")
    end
  end

  describe "the Threads card" do
    before do
      sign_in!
      allow_any_instance_of(Whoop).to receive(:configured?).and_return(false)
      stub_env("THREADS_APP_ID" => "app-id", "THREADS_APP_SECRET" => "app-secret")
    end

    it "offers the authorize link when no account is attached" do
      get "/connected-apps"

      expect(response.body).to include(I18n.t("admin.networks.threads"))
      expect(response.body).to include("/connected-apps/threads/authorize")
    end

    # Unlike Bluesky and Mastodon, this one needs app credentials in the environment.
    it "leaves the card off the page without the Meta app credentials" do
      stub_env("THREADS_APP_ID" => nil)

      get "/connected-apps"

      expect(response.body).not_to include(I18n.t("admin.networks.threads"))
      expect(response.body).not_to include("/connected-apps/threads/authorize")
    end

    context "when an account is connected" do
      before do
        ThreadsCredentials.store_account(
          access_token: "a-long-lived-token", expires_in: 60.days.to_i,
          user_id: "12345", username: "me"
        )
      end

      it "names the account and offers Disconnect" do
        get "/connected-apps"

        expect(response.body).to include(I18n.t("admin.connected_apps.account.threads", account: "@me"))
        expect(response.body).to match(%r{<form[^>]*action="/connected-apps/threads"}m)
        expect(response.body).to include('name="_method" value="delete"')
      end

      it "never renders the stored token" do
        get "/connected-apps"

        expect(response.body).not_to include("a-long-lived-token")
      end

      # ⚠️ An expired Threads token cannot be renewed. Thus a refused refresh must reach the owner
      # while the token still works, exactly as a refused Whoop refresh does.
      context "and the last refresh was refused" do
        before { ThreadsCredentials.record_refresh_error(400) }

        it "flags it and offers Reconnect alongside Disconnect" do
          get "/connected-apps"

          expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect_title", app: I18n.t("admin.networks.threads")))
          expect(response.body).to include(I18n.t("admin.connected_apps.threads.consequence"))
          expect(response.body).to include("400")
          expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect"))
          expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect"))
        end
      end

      # ⚠️ The dead token stays in the store, thus `connected?` stays true. Without this state the
      # card showed a green badge for an account that could not post.
      context "and the token expired" do
        before { $redis.hset(ThreadsCredentials::REDIS_KEY, "expires_at", Time.utc(2026, 8, 20, 12).iso8601) }

        it "flags it with the date and offers Reconnect" do
          get "/connected-apps"

          expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect_title", app: I18n.t("admin.networks.threads")))
          expect(response.body).to include(
            "#{t_before("admin.connected_apps.threads.expired_on", :date)}August 20, 2026"
          )
          expect(response.body).to include(I18n.t("admin.connected_apps.show.reconnect"))
          expect(response.body).to include(I18n.t("admin.connected_apps.show.disconnect"))
        end
      end
    end
  end

  describe "without an owner session" do
    it "redirects the page to the login screen" do
      get "/connected-apps"
      expect(response).to redirect_to("/signin")
    end

    it "refuses the disconnect action" do
      expect_any_instance_of(Whoop).not_to receive(:disconnect!)

      delete "/connected-apps/whoop"

      expect(response).to redirect_to("/signin")
    end
  end
end
