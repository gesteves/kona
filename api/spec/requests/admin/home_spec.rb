require "rails_helper"

RSpec.describe "Admin home", type: :request do
  include_context "the admin UI"

  # The variant and the words of each item of the toast stack.
  def toast_items
    stack = response.body[%r{<wa-toast\b.*?</wa-toast>}m].to_s

    stack.scan(%r{<wa-toast-item variant="([^"]+)">(.*?)</wa-toast-item>}m).map do |variant, message|
      [ variant, CGI.unescapeHTML(message) ]
    end
  end

  it "redirects to the login screen when signed out, remembering where we were headed" do
    get "/"

    expect(response).to redirect_to("/signin")

    sign_in_as(email: owner_email)
    expect(response).to redirect_to("/")
  end

  context "when signed in as the owner" do
    before { sign_in_as(email: owner_email) }

    it "renders the shell" do
      get "/"

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("<wa-page")
      # The page shows no title, and a screen reader still gets it.
      expect(response.body).to match(%r{<header class="[^"]*wa-visually-hidden">\s*<h1 class="admin-main__title">Home</h1>})
    end

    # ⚠️ The fragment views have the data-live-update-* attributes. An admin page must never have
    # one, and no cache must hold an admin page.
    it "is never stored, never indexed, and carries no widget cache policy" do
      get "/"

      expect(response.headers["Cache-Control"]).to eq("no-store")
      expect(response.headers["X-Robots-Tag"]).to eq("noindex, nofollow")
      expect(response.headers["CDN-Cache-Control"]).to be_nil
    end

    # The escape of ERB is the only thing between an attack in a contact submission and a script
    # that runs on the quarantine page, and that page is one click from an action that deletes data.
    # The CSP is the second layer.
    it "carries a Content-Security-Policy" do
      get "/"

      policy = response.headers["Content-Security-Policy-Report-Only"]
      expect(policy).to be_present
      expect(policy).to include("default-src 'self'")
      expect(policy).to include("frame-ancestors 'none'")
      expect(policy).to include("base-uri 'none'")
      # The location picker loads Mapbox GL JS from the CDN of Mapbox at run time.
      expect(policy).to include("https://api.mapbox.com")
    end

    # ⚠️ The nonce is what lets the inline dark-mode script run. Without it, the admin renders in the
    # light theme until the bundle loads, on each page, and a person would examine the CSP last.
    it "nonces the inline theme script rather than allowing inline script wholesale" do
      get "/"

      policy = response.headers["Content-Security-Policy-Report-Only"]
      nonce = policy[/'nonce-([^']+)'/, 1]
      expect(nonce).to be_present
      expect(response.body).to include(%(<script nonce="#{nonce}">))

      # ⚠️ script-src must not use unsafe-inline. style-src still needs it, because Web Awesome and
      # Mapbox both write styles at run time. That is why the nonce applies to script-src only.
      expect(policy[/script-src [^;]+/]).not_to include("'unsafe-inline'")
      expect(policy[/style-src [^;]+/]).to include("'unsafe-inline'")
    end

    # ⚠️ With no declaration, the browser keeps the last icon that it saw for this origin, which is
    # the icon of Sidekiq. Sidekiq::Web has one and it is on the same host.
    it "declares its own favicon" do
      get "/"

      expect(response.body).to include('<link rel="icon" href="/favicon.ico"')
    end

    it "puts the site wordmark at the top of the sidebar, linking home" do
      get "/"

      link = response.body[/<a\b[^>]*slot="navigation-header"[^>]*>/]
      expect(link).to include('href="/"')
      expect(link).to include(%(aria-label="#{I18n.t("admin.layout.home")}"))
      expect(response.body).to include("741.59 202.81") # the logo's viewBox
    end

    # A phone has no sidebar, thus Home has its own copy of the mark. No other page has one.
    it "puts a second wordmark on Home only" do
      get "/"
      expect(response.body).to include("admin-wordmark--phone")

      get "/contentful/uploads"
      expect(response.body).not_to include("admin-wordmark--phone")
    end

    # ⚠️ Use a Web Awesome component in place of a native element wherever one exists. `button_to`
    # would write a native <button>. form_with with a <wa-button> that is part of the form keeps the
    # admin on one set of components. A plain <button> in the server HTML means that one came back:
    # wa-button renders its own button in a shadow root, thus no code here must have one.
    it "renders actions as Web Awesome buttons, not native ones" do
      get "/"

      expect(response.body).to include("<wa-button type=\"submit\"")
      expect(response.body).not_to include("<button")
    end
    it "opens Sidekiq in a new tab, and only Sidekiq" do
      get "/"

      # The test matches one attribute at a time, and not with one regex, because the order of the
      # attributes from Rails is not part of the contract.
      sidekiq_link = response.body.scan(/<wa-button\b[^>]*>/).find { |tag| tag.include?('href="/sidekiq"') }

      expect(sidekiq_link).to include('target="_blank"')
      expect(sidekiq_link).to include('rel="noopener"')
      expect(response.body).to include(I18n.t("admin.nav.new_tab"))
      # A link in the app must not have the external mark.
      expect(response.body.scan('target="_blank"').length).to eq(1)
    end

    # ⚠️ The flash is a TOAST and no longer a callout at the top of the page. It renders as a
    # <wa-toast-item> in the stack that the layout puts outside <wa-page>, and <wa-toast> starts the
    # timer of each item that its slot receives. Thus the server needs no code to show one.
    describe "the flash" do
      it "renders a notice as a success item of the toast stack" do
        delete "/connected-apps/bluesky"
        follow_redirect!

        expect(toast_items).to eq([ [ "success", I18n.t("admin.bluesky.flash.disconnected") ] ])
      end

      it "renders an alert as a danger item" do
        allow_any_instance_of(SpamQuarantine).to receive(:take).and_return(nil)
        allow_any_instance_of(SpamQuarantine).to receive(:all).and_return([])

        post "/spam/missing/not-spam"
        follow_redirect!

        expect(toast_items).to eq([ [ "danger", I18n.t("admin.spam.flash.gone") ] ])
      end

      it "renders an empty stack, and never a callout, when there is nothing to say" do
        get "/"

        expect(toast_items).to be_empty
        expect(response.body).to include("<wa-toast ")
        expect(response.body).not_to include("<wa-callout")
      end
    end

    # ⚠️ Home is the destination of a sign-in, thus only the frame reads Intervals.icu.
    it "loads the newest activities in a frame, with no upstream request" do
      expect(Intervals).not_to receive(:new)

      get "/"

      expect(response.body).to match(%r{<turbo-frame id="latest-activities" src="/activities/latest" target="_top">})
    end

    it "says so when nothing is scheduled, and shows no alert" do
      get "/"

      expect(response.body).to include(I18n.t("admin.home.show.scheduled.empty"))
      expect(response.body).not_to include("alert-panel")
    end

    it "shows what needs the owner" do
      allow_any_instance_of(SpamQuarantine).to receive(:count).and_return(2)
      allow_any_instance_of(Whoop).to receive_messages(configured?: true, connected?: true, refresh_error: { code: 401, at: nil })

      get "/"

      panel = response.body[%r{<section class="alert-panel".*?</section>}m]
      expect(panel).to include(I18n.t("admin.home.show.alerts.spam.title", count: 2), I18n.t("admin.connected_apps.whoop.impact"),
                               I18n.t("admin.home.show.alerts.app.title", name: I18n.t("admin.networks.whoop")), 'href="/spam"', 'href="/connected-apps"')
    end

    describe "the menu of a scheduled item" do
      def scheduled(text: "Hi", editable: false)
        post = instance_double(ScheduledPost, id: "3aaa", at: 1.day.from_now, story?: false, text: text, photo_count: 0, networks: %w[Bluesky], editable?: editable)
        allow(ScheduledPost).to receive(:all).and_return([ post ])
      end

      it "opens a post on the Social page, when its draft is there" do
        scheduled(editable: true)
        get "/"
        expect(response.body).to include('<wa-dropdown-item value="schedule-3aaa-edit">', I18n.t("admin.home.show.menu.post.edit"))
        expect(response.body).to match(%r{<form id="schedule-3aaa-edit" hidden="hidden" action="/social"[^>]* method="get">\s*<input type="hidden" name="edit" value="3aaa"})

        scheduled
        get "/"
        expect(response.body).not_to include("schedule-3aaa-edit")
      end

      it "asks before it posts or cancels a post" do
        text = "<b>Race</b> day"
        scheduled(text: text)

        get "/"

        %w[now cancel].each do |action|
          expect(response.body).to include(%(<wa-dropdown-item value="schedule-3aaa-#{action}">), %(<wa-dialog id="schedule-3aaa-#{action}"))
        end
        expect(response.body.scan('action="/social/scheduled/3aaa"').length).to eq(2)
        expect(response.body).to include(ERB::Util.html_escape(text))
        expect(response.body).not_to include(text)
      end

      it "acts at once on a republish" do
        allow(SiteBuildJob).to receive(:scheduled_at).and_return(10.minutes.from_now)

        get "/"

        expect(response.body).to match(%r{<form id="schedule-republish-now" hidden="hidden" action="/republish/now"})
        expect(response.body).to match(%r{<form id="schedule-republish-cancel" hidden="hidden" action="/republish"})
      end
    end

    it "gets a status for each record that publishes" do
      allow_any_instance_of(UploadLibrary).to receive(:all).and_return([ { "id" => "a1", "title" => "Photo", "status" => "processing" } ])

      get "/"

      expect(response.body).to include('data-job-status-url-value="/contentful/uploads/status"',
                                       'data-job-status-id="a1" data-job-status-state="processing"')
    end

    describe "the Spam badge" do
      it "counts what's waiting in the spam quarantine" do
        allow_any_instance_of(SpamQuarantine).to receive(:count).and_return(3)

        get "/"

        expect(response.body).to match(%r{<wa-badge[^>]*>3</wa-badge>})
        expect(response.body).to include(%(<span class="wa-visually-hidden">#{I18n.t("admin.nav.waiting", count: 3)}</span>))
        expect(response.body).to include(I18n.t("admin.nav.more_attention"))
      end

      # A badge with a zero gives no information.
      it "is absent when the queue is empty" do
        allow_any_instance_of(SpamQuarantine).to receive(:count).and_return(0)

        get "/"

        expect(response.body).not_to include("<wa-badge")
        expect(response.body).not_to include(I18n.t("admin.nav.more_attention"))
      end
    end

    it "counts the apps that need attention beside Connected apps" do
      allow_any_instance_of(Whoop).to receive_messages(configured?: true, connected?: true,
                                                       refresh_error: { code: 401, at: nil })

      get "/"

      expect(response.body).to match(%r{<wa-badge[^>]*>1</wa-badge>})
      expect(response.body).to include(%(<span class="wa-visually-hidden">#{I18n.t("admin.nav.attention", count: 1)}</span>))
      expect(response.body).to include(I18n.t("admin.nav.more_attention"))
    end

    it "names the stored location beside Location" do
      stub_env("LOCATION" => nil)
      $redis.set(Location::LOCATION_CACHE_KEY, "43.48,-110.76")
      Location.store_name(43.48, -110.76, "Jackson Hole")

      get "/"

      expect(response.body).to include('<span slot="end" class="admin-nav__note">Jackson Hole</span>')
    end

    # <wa-page> moves one copy of the nav between the desktop sidebar and the mobile drawer. Thus a
    # second copy in the markup would appear two times on the desktop. Each link to a page needs
    # data-drawer="close", or the drawer stays open over the page that the link goes to.
    it "writes the navigation once, with drawer-closing links" do
      get "/"

      expect(response.body.scan('slot="navigation"').length).to eq(1)
      expect(response.body).to include('data-drawer="close"')
    end

    # ⚠️ icon_svg returns a plain String, thus ERB escapes it without `raw`. The nav and the menu
    # button then show their SVG source as text.
    it "renders the nav and toggle icons as markup rather than escaped text" do
      get "/"

      expect(response.body).to match(/<svg [^>]*class="stub-icon"/)
      expect(response.body).not_to include("&lt;svg")
    end

    describe "the nav groups" do
      it "points the list of Site at its caption" do
        get "/"

        # ⚠️ The id comes from the :key of the group, and NOT from the label. Thus a change to a
        # word cannot move an id, and this spec keeps the id as a literal.
        label = I18n.t("admin.nav.groups.site")
        expect(response.body).to include(%(<div class="admin-nav__group-label wa-desktop-only" id="admin-nav-site">#{label}</div>),
                                         'aria-labelledby="admin-nav-site"')
      end

      it "has one list with no caption before it, with a name for a screen reader" do
        get "/"

        page = Nokogiri::HTML(response.body)
        list = page.at_css(%(.admin-nav__group ul[aria-label="#{I18n.t("admin.nav.groups.main")}"]))
        expect(list.css("wa-button").pluck("href")).to eq(%w[/ /social /activities /contentful/uploads])
        expect(page.css(".admin-nav__group-label").size).to eq(1)
      end
    end

    describe "the tab bar of a phone" do
      # The tab bar, and the tags of its buttons.
      def tab_bar = response.body[%r{<nav slot="footer".*?</nav>}m]
      def tabs = tab_bar.scan(/<wa-button\b[^>]*>/)

      it "links to the three main pages, and More opens the drawer" do
        get "/"

        expect(tabs.map { |tag| tag[/href="([^"]+)"/, 1] }).to eq([ "/", "/social", "/activities", nil ])
        expect(tabs.last).to include("data-toggle-nav")
        [ I18n.t("admin.pages.home"), I18n.t("admin.pages.social"), I18n.t("admin.pages.share_cards"),
          I18n.t("admin.nav.more") ].each { |label| expect(tab_bar).to include(label) }
      end

      # ⚠️ The More sheet is the same markup as the sidebar. Without this class, a phone has each link
      # of the tab bar two times.
      it "keeps its three pages out of the More sheet" do
        get "/"

        nav = response.body[%r{<nav slot="navigation".*?</nav>}m]
        items = nav.scan(%r{<li\b[^>]*>.*?</li>}m)
        desktop_only = items.select { |item| item[/<li\b[^>]*>/].include?("wa-desktop-only") }

        expect(desktop_only.map { |item| item[/href="([^"]+)"/, 1] }).to eq(%w[/ /social /activities])
        expect(items.length).to eq(7)
      end

      it "marks More on a page that is in the sheet" do
        get "/contentful/uploads"
        expect(tabs.last).to include("aria-current")

        get "/"
        expect(tabs.last).not_to include("aria-current")
        expect(tabs.first).to include('aria-current="page"')
      end
    end
  end
end
