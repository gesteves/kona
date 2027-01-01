Rails.application.routes.draw do
  # spec/routing/routes_guard_spec.rb enforces two rules here: the *unmatched catch-all must stay
  # the last route, and RACK_ATTACK_KNOWN_PREFIXES (config/initializers/rack_attack.rb) must
  # contain each top-level prefix.

  # The health check: 200 if the app starts correctly, and 500 if it does not.
  get "up" => "rails/health#show", as: :rails_health_check

  # The widget fragments (HTML) that go into the static site.
  scope "widgets", module: "widgets", as: "widgets" do
    get "activity-stats" => "activity_stats#show"

    get "weather/current" => "weather#current"

    # The featured event contains the weather for the day of the race.
    get "events/upcoming" => "events#upcoming"

    # The Plausible analytics give the order at request time. The home page and a Page call this.
    # An entry page does not: it already has its own recirculation sections.
    get "articles/trending" => "articles#trending"

    get "plausible/pageviews/:id" => "plausible#pageviews"
    get "whoop" => "whoop#show"
  end

  # The structured-data endpoints. They take or give data, and not widget markup.
  scope "api", module: "api", as: "api" do
    # Sets the current location and sends it to Intervals.icu.
    post "location" => "location#create"

    # Sends a body weight to Intervals.icu and to Strava.
    post "weight" => "weight#create"

    # Sends a cycling FTP to Intervals.icu and to Strava.
    post "ftp" => "ftp#create"

    # The contact form of the public site, through the web proxy. A browser can reach it, and it
    # cannot reach the other /api/* paths.
    post "contact" => "contact#create"

    # The standard.site DID and publication URI that the web build reads. This is public.
    get "standard-site" => "standard_site#show"

    # Builds and deploys the static web site again. A Redis lock in the controller limits the
    # rate, and rack-attack does not.
    post "build" => "build#create"

    # Records the time of a deploy that completed. The deploy job of web.yml calls it.
    post "build/published" => "build#published"

    # Changes the Font Awesome list that the web build posts into rendered SVGs.
    post "icons" => "icons#create"

    # The nearest neighbors of each entry. The web build renders them as the static "You May Also
    # Like" section of each article.
    get "related" => "related#show"

    # A photo of a draft on the Social page, for Meta to GET. This is public, and the
    # signature is the permission. ⚠️ It has no extension, because zone rule 2 matches by extension.
    get "social-photos/:id/:signature" => "social_photos#show", as: :social_photo,
        constraints: { id: /\h{32}/, signature: /\h{64}/ }
  end

  # The inbound webhooks, with one controller for each service.
  scope "webhooks", module: "webhooks", as: "webhooks" do
    # Syncs the PDS records, the image mirror, and the static site. It needs an HMAC.
    post "contentful" => "contentful#create"

    # A new Whoop workout starts the description of its activity. It needs an HMAC.
    post "whoop" => "whoop#create"

    # A new Strava activity starts its description. The GET answers the subscription challenge.
    # ⚠️ Strava does not sign an event: refer to Webhooks::StravaController.
    get  "strava" => "strava#show"
    post "strava" => "strava#create"
  end

  # Each route below is for the owner, and Rails draws it only off the public API hostname.
  # `API_HOST` names that hostname. Where it has a value, these paths go to the 404 catch-all
  # there, thus the public host serves only `/up` and the three machine namespaces above. With no
  # value (dev, CI, and the .fly.dev origin), Rails draws them on each host.
  #
  # ⚠️ The SBFM skip rule of the zone covers the public host and not the admin host. This
  # constraint is what makes that rule safe: a route outside this block is available on the public
  # host, with Super Bot Fight Mode off.
  # spec/requests/host_constraints_spec.rb enforces this.
  #
  # ⚠️ Read the `Host` header, and not `request.host`. Rails gives `X-Forwarded-Host` first, with no
  # check of the proxy, thus a client could send the admin host in that header on the public host.
  admin_only = lambda do |request|
    api_host = ENV["API_HOST"].presence
    host = request.get_header("HTTP_HOST").to_s.sub(/:\d+\z/, "")
    api_host.nil? || !host.casecmp?(api_host)
  end

  constraints(admin_only) do
    # The owner authentication: Google OAuth for OWNER_EMAIL only. Middleware does the OmniAuth
    # request phase before the routing, thus only these four paths need routes. For the same
    # reason that phase stays available on the API host. The callback below is not available
    # there, thus a sign-in cannot complete there.
    get  "/signin" => "sessions#new"
    post "/signout" => "sessions#destroy"
    get  "/auth/google_oauth2/callback" => "sessions#create"
    get  "/auth/failure" => "sessions#failure"

    # The owner session controls this, through the Rack guard in
    # config/initializers/sidekiq.rb.
    mount Sidekiq::Web => "/sidekiq"

    # The admin UI for the owner. The owner session in Admin::BaseController controls it. Rails
    # draws it at the root, and not below /admin: these routes exist only on the admin host, where
    # the prefix would repeat the hostname.
    #
    # ⚠️ Thus the admin pages use top-level paths on this host. Check a new page against the
    # scanner-noise custom rule of the zone before you add it. That rule blocks full prefix
    # families (`/config/`, `/home/`, `/analytics/`, `/deploy/`, and more) in the full zone, and
    # it would 403 a page with one of those names. Refer to docs/cloudflare.md.
    scope module: "admin" do
      root to: "home#show"
      get    "connected-apps"       => "connected_apps#show",  as: :connected_apps

      # Whoop does the same OAuth round trip as Threads and Strava, with app credentials from the
      # environment. ⚠️ Its two paths are at the top level, and not below /connected-apps:
      # WHOOP_REDIRECT_URI and the Whoop dashboard name the callback, and both must name the admin
      # host, not the API host.
      get    "whoop/auth"           => "whoop#authorize", as: :whoop_authorize
      get    "whoop/callback"       => "whoop#callback",  as: :whoop_callback
      delete "connected-apps/whoop" => "whoop#destroy",   as: :whoop_connection

      # Bluesky connects with a form, and not with an OAuth redirect, thus it has its own page.
      get    "connected-apps/bluesky" => "bluesky#show",    as: :bluesky_connection
      post   "connected-apps/bluesky" => "bluesky#create",  as: nil
      delete "connected-apps/bluesky" => "bluesky#destroy", as: nil

      # Mastodon does an OAuth round trip, and the owner must name an instance first: this app
      # registers itself on that instance and has no client before that. Thus it has a form.
      # ⚠️ The callback stays below /connected-apps, and it is not a top-level /mastodon path. Thus
      # it needs no new prefix in RACK_ATTACK_KNOWN_PREFIXES and no new name in the scanner-noise
      # rule of the zone.
      get    "connected-apps/mastodon"          => "mastodon#show",     as: :mastodon_connection
      post   "connected-apps/mastodon"          => "mastodon#create",   as: nil
      delete "connected-apps/mastodon"          => "mastodon#destroy",  as: nil
      get    "connected-apps/mastodon/callback" => "mastodon#callback", as: :mastodon_callback

      # Threads does an OAuth round trip with app credentials from the environment, thus it needs
      # no form. The callback stays below /connected-apps for the same reason as the Mastodon one.
      get    "connected-apps/threads/authorize" => "threads#authorize", as: :threads_authorize
      get    "connected-apps/threads/callback"  => "threads#callback",  as: :threads_callback
      delete "connected-apps/threads"           => "threads#destroy",   as: :threads_connection

      # Instagram does the same OAuth round trip as Threads.
      get    "connected-apps/instagram/authorize" => "instagram#authorize", as: :instagram_authorize
      get    "connected-apps/instagram/callback"  => "instagram#callback",  as: :instagram_callback
      delete "connected-apps/instagram"           => "instagram#destroy",   as: :instagram_connection

      # Strava does the same OAuth round trip as Threads, with app credentials from the environment.
      get    "connected-apps/strava/authorize" => "strava#authorize", as: :strava_authorize
      get    "connected-apps/strava/callback"  => "strava#callback",  as: :strava_callback
      delete "connected-apps/strava"           => "strava#destroy",   as: :strava_connection

      # TrainerRoad is a calendar feed and not an account with an OAuth flow: the URL is the
      # connection. Thus it needs a form of its own, as Bluesky does.
      get    "connected-apps/trainerroad" => "trainer_road#show",    as: :trainer_road_connection
      post   "connected-apps/trainerroad" => "trainer_road#create",  as: nil
      delete "connected-apps/trainerroad" => "trainer_road#destroy", as: nil

      # The current location, on a map. The POST writes the same Redis key as the POST /api/location
      # that needs a bearer token, through Location.store. The lookup finds an address or names a
      # pair of coordinates. It writes nothing, thus the page can hold a change before the save.
      get  "location"        => "location#show",   as: :location
      get  "location/lookup" => "location#lookup", as: :location_lookup
      post "location"        => "location#create"

      # Builds and deploys the static site again, now or at a time that the owner picks. It adds
      # the same SiteBuildJob that a Contentful publish and POST /api/build add, with its own event
      # type. There is no page here: the form of the nav posts to the first path, and the menu of
      # the Home page uses the other two.
      post   "republish"     => "republish#create", as: :republish
      post   "republish/now" => "republish#now",    as: :republish_now
      delete "republish"     => "republish#destroy"

      # The Social page, which drafts one post for the connected social accounts. The nav
      # always holds it, and the page renders with no account connected: each row is then disabled.
      # The POST adds one job for each network that the owner ticked.
      get  "social" => "social#show", as: :social
      post "social" => "social#create"
      # The Story form of that page, which posts photos to the Instagram story.
      post "social/story" => "social_stories#create", as: :social_story

      # A post or a story that waits for its time: post it now, or cancel it. The Home page has both.
      post   "social/scheduled/:id" => "scheduled_posts#create", as: :scheduled_post,
             constraints: { id: /[\w-]+/ }
      delete "social/scheduled/:id" => "scheduled_posts#destroy", constraints: { id: /[\w-]+/ }

      # The photos of a draft. The composer uploads each one at the moment the owner picks it, and
      # the form then carries the id.
      post "social/photos"     => "social_photos#create", as: :social_photos
      get  "social/photos/:id" => "social_photos#show",   as: :social_photo, constraints: { id: /\h{32}/ }
      # The alt text of one photo, from Claude. The Generate control of a tile posts here.
      post "social/photos/:id/alt" => "social_photos#alt", as: :social_photo_alt, constraints: { id: /\h{32}/ }

      # The text of each post as each network gets it.
      # ⚠️ It is a POST, and not a GET: a draft is much larger than a query string should carry.
      post "social/preview/text"  => "social#preview_text",  as: :social_preview_text
      # The picture of the link card. It is a proxy, and not a link to the other host: the CSP of
      # the admin has `img-src :self`. Refer to .claude/rules/admin-social.md.
      get "social/preview/image" => "social#preview_image", as: :social_preview_image
      # The card of the link that the owner pasted.
      get "social/preview"       => "social#preview",       as: :social_preview

      # The Images page of the admin, which puts an image into the space as a published asset.
      # ⚠️ `contentful/uploads/status` and `contentful/uploads/files` are static segments. The `:id`
      # of a record is 32 hex digits, thus that route cannot take either one. Keep that constraint,
      # and keep both static segments above any `:id` route with no constraint.
      get    "contentful/uploads"        => "contentful_uploads#index",   as: :contentful_uploads
      post   "contentful/uploads"        => "contentful_uploads#create"
      get    "contentful/uploads/status" => "contentful_uploads#status",  as: :contentful_uploads_status
      delete "contentful/uploads/:id"    => "contentful_uploads#destroy", as: :contentful_upload,
             constraints: { id: /\h{32}/ }
      post   "contentful/uploads/:id/retry" => "contentful_uploads#retry", as: :contentful_upload_retry,
             constraints: { id: /\h{32}/ }
      get    "contentful/uploads/:id/thumbnail" => "contentful_uploads#thumbnail", as: :contentful_upload_thumbnail,
             constraints: { id: /\h{32}/ }

      # One picked file, before the owner submits the form. The page uploads each one at the moment
      # the owner picks it, and the form then carries the id.
      post "contentful/uploads/files"         => "contentful_upload_files#create",
           as: :contentful_upload_files
      get  "contentful/uploads/files/:id"     => "contentful_upload_files#show",
           as: :contentful_upload_file, constraints: { id: /\h{32}/ }
      post "contentful/uploads/files/:id/alt" => "contentful_upload_files#alt",
           as: :contentful_upload_file_alt, constraints: { id: /\h{32}/ }

      # The spam quarantine of the contact form. It is not `/contact`, on purpose, because that is
      # the path of the public form (POST /api/contact), and nothing here takes a submission.
      get    "spam"              => "spam#index",    as: :spam
      post   "spam/:id/not-spam" => "spam#not_spam", as: :spam_not_spam
      get    "spam/:id"          => "spam#show",     as: :spam_message
      delete "spam/:id"          => "spam#destroy",  as: nil

      # The old addresses of the Activities page, for a bookmark or an open tab.
      get "course-maps" => redirect("/activities")
      get "share-cards" => redirect("/activities"), as: nil
      get "share-cards/*path" => redirect("/activities/%{path}")

      # The share cards: one activity of Intervals.icu as an image for social media. The id is the
      # one of Intervals.icu, for example "i228238799".
      # ⚠️ `activities/list` is the frame of the index, and `activities/latest` is the frame of
      # the Home page. Thus an upstream failure is not in the path of a page.
      get "activities"        => "share_cards#index",      as: :share_cards
      get "activities/list"   => "share_cards#activities", as: :share_card_activities
      get "activities/latest" => "share_cards#latest",     as: :latest_share_card_activities
      scope "activities/:id", constraints: { id: /i?\d+/ } do
        get   "/"                => "share_cards#show",     as: :share_card
        patch "/"                => "share_cards#update"
        get   "status"           => "share_cards#status",   as: :share_card_status
        get   "thumbnail"        => "share_cards#thumbnail", as: :share_card_thumbnail
        post  "reload"           => "share_cards#reload",   as: :share_card_reload
        post  "reset"            => "share_cards#reset",    as: :share_card_reset
        post  "summary"          => "share_cards#summary",  as: :share_card_summary
        get   "preview/:format_name"  => "share_cards#preview",  as: :share_card_preview,  constraints: { format_name: /story|post|square|wide|stats|stats_row/ }
        get   "map/:format_name"      => "share_cards#map",      as: :share_card_map,      constraints: { format_name: /story|post|wide/ }
        post  "post/:format_name"     => "share_cards#compose",  as: :share_card_compose,  constraints: { format_name: /story|post|square|wide/ }

        # The course map: an image of the route only, for an article.
        # ⚠️ The server makes each image, and no image comes from Mapbox to the browser: its URL has a token.
        scope "course-map" do
          get   "/"              => "course_maps#show",     as: :course_map
          patch "/"              => "course_maps#update"
          get   "status"         => "course_maps#status",   as: :course_map_status
          post  "reload"         => "course_maps#reload",   as: :course_map_reload
          get   "preview/:shape" => "course_maps#preview",  as: :course_map_preview, constraints: { shape: /landscape|square/ }
          get   "layer/:shape"   => "course_maps#layer",    as: :course_map_layer,   constraints: { shape: /landscape|square/ }
          post  "download"       => "course_maps#download", as: :course_map_download
          post  "draft"          => "course_maps#draft",    as: :course_map_draft
        end
      end
    end
  end

  # The public API host has no UI, thus this sends a browser that comes to it to the true site.
  # Rails draws it after the block above, thus on the admin host the home page takes "/" first.
  # Rails evaluates the block for each request, thus it follows SITE_URL and contains no host.
  get "/" => redirect(status: 301) { "#{ENV['SITE_URL'].to_s.chomp('/')}/" }

  # The catch-all, mostly for vulnerability scanners. A controller answers them, and the code does
  # not raise a RoutingError. Thus one lograge 404 line replaces a backtrace of many lines.
  # ⚠️ This must stay last. spec/routing/routes_guard_spec.rb enforces this.
  match "*unmatched", to: "application#route_not_found", via: :all
end
