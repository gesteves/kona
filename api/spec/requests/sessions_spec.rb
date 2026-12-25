require "rails_helper"

RSpec.describe "Owner sessions", type: :request do
  include_context "the admin UI"

  describe "GET /signin" do
    it "renders the Google sign-in button" do
      get "/signin"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("admin.sign_in.google"))
    end

    # The page renders through layouts/auth, thus it needs the esbuild output that Propshaft gives a
    # fingerprint. With no build, Propshaft raises MissingAssetError and gives no smaller result.
    # That is why CI must run `npm run build` before rspec.
    it "links the compiled admin bundle" do
      get "/signin"
      expect(response.body).to match(%r{/assets/admin-[0-9a-f]+\.css})
      expect(response.body).to match(%r{/assets/admin-[0-9a-f]+\.js})
    end

    # ⚠️ Turbo Drive cannot follow the cross-origin redirect to Google, thus the form must not use
    # it.
    it "opts the sign-in form out of Turbo" do
      get "/signin"
      expect(response.body).to include('data-turbo="false"')
    end

    # ⚠️ icon_svg returns a plain String, thus ERB escapes it without `raw`. You can see that
    # failure: the escaped markup goes into the button as text and makes the button a few thousand
    # pixels wide.
    it "renders the Google mark as markup rather than escaped text" do
      get "/signin"
      expect(response.body).to match(/<svg [^>]*class="stub-icon"/)
      expect(response.body).not_to include("&lt;svg")
    end

    # This is the one page for the owner that a visitor can reach with no session, thus it is the
    # one page that a crawler can reach. ⚠️ The header does more than the meta tag: robots.txt
    # refuses this host, thus a crawler never gets the page and never sees the tag, but a search
    # engine can still index the URL from an external link.
    it "tells crawlers not to index it, by header and by meta tag" do
      get "/signin"

      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.body).to include('<meta name="robots" content="noindex">')
    end

    # The page has the button only, on purpose: no heading and no other text.
    it "renders nothing but the sign-in button" do
      get "/signin"

      expect(response.body).not_to include("<h1")
      expect(response.body).not_to include("<p")
    end
  end

  describe "the OAuth callback" do
    it "signs in the owner (verified, matching email) and redirects to the admin home page" do
      sign_in_as(email: owner_email)
      expect(response).to redirect_to("/")
    end

    it "returns the owner to the page they were headed to before signing in" do
      get "/whoop/auth" # unauthenticated → stashes return_to, redirects to /signin
      expect(response).to redirect_to("/signin")

      sign_in_as(email: owner_email)
      expect(response).to redirect_to("/whoop/auth")
    end

    # ⚠️ A `fetch` follows a redirect, and it would read the login page as its answer.
    it "answers a JSON request with a 401, and keeps the page that the owner wanted" do
      get "/whoop/auth"
      get "/location/lookup", headers: { "Accept" => "application/json" }
      expect(response).to have_http_status(:unauthorized)

      sign_in_as(email: owner_email)
      expect(response).to redirect_to("/whoop/auth")
    end

    # The session is a cookie, and a long path would overflow it.
    it "goes to the sign-in page for a path that is too long to keep" do
      get "/social", params: { text: "a" * 5000 }
      expect(response).to redirect_to("/signin")

      sign_in_as(email: owner_email)
      expect(response).to redirect_to("/")
    end

    it "rejects a non-owner email with 403 and no session" do
      sign_in_as(email: "someone-else@example.com")
      expect(response).to have_http_status(:forbidden)

      get "/whoop/auth"
      expect(response).to redirect_to("/signin")
    end

    it "rejects an unverified email with 403" do
      sign_in_as(email: owner_email, verified: false)
      expect(response).to have_http_status(:forbidden)
    end

    it "rejects when OWNER_EMAIL is not configured" do
      stub_env("OWNER_EMAIL" => nil)
      sign_in_as(email: owner_email)
      expect(response).to have_http_status(:forbidden)
    end
  end

  # The stored path decides where the browser goes after the sign-in. A value that names another
  # site must give the admin home page, and not an open redirect.
  describe "the return path after the sign-in" do
    def safe_return_path(path)
      SessionsController.new.send(:safe_return_path, path)
    end

    it "keeps a path on this host, with its query" do
      expect(safe_return_path("/connected-apps?tab=social")).to eq("/connected-apps?tab=social")
    end

    [ nil, "", "connected-apps", "https://evil.example", "//evil.example/x", "/\\evil.example/x" ].each do |path|
      it "gives the admin home page for #{path.inspect}" do
        expect(safe_return_path(path)).to eq("/")
      end
    end
  end

  # ⚠️ Rack writes the cookie again at each request, thus `expire_after` alone never ends a session
  # that the owner uses. The sign-in time is the limit.
  describe "the maximum session age" do
    include ActiveSupport::Testing::TimeHelpers

    it "ends a session that is older than MAX_SESSION_AGE, although each visit renewed the cookie" do
      travel_to Time.utc(2026, 10, 1, 12, 0) do
        sign_in_as(email: owner_email)
      end

      travel_to Time.utc(2026, 10, 10, 12, 0) do
        get "/whoop/auth"
        expect(response).not_to redirect_to("/signin")
      end

      travel_to Time.utc(2026, 10, 16, 12, 0) do
        get "/whoop/auth"
        expect(response).to redirect_to("/signin")
      end
    end

    it "closes the Sidekiq UI to a session that is older than MAX_SESSION_AGE" do
      travel_to Time.utc(2026, 10, 1, 12, 0) do
        sign_in_as(email: owner_email)
      end

      travel_to Time.utc(2026, 10, 10, 12, 0) do
        get "/signin"
      end

      travel_to Time.utc(2026, 10, 16, 12, 0) do
        get "/sidekiq"
        expect(response).to redirect_to("/signin")
      end
    end

    it "refuses an owner session with no sign-in time" do
      expect(Authentication.owner_session?({ "owner_email" => owner_email })).to be(false)
    end

    it "accepts an owner session inside the limit" do
      session = { "owner_email" => owner_email, "signed_in_at" => 1.day.ago.to_i }
      expect(Authentication.owner_session?(session)).to be(true)
    end
  end

  describe "POST /signout" do
    it "clears the owner session" do
      sign_in_as(email: owner_email)
      post "/signout"
      expect(response).to redirect_to("/signin")

      get "/whoop/auth"
      expect(response).to redirect_to("/signin")
    end
  end
end
