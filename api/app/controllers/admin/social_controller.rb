module Admin
  # The Social page: the owner pastes a link, drafts one body, and the action adds one post
  # job for each network that they ticked.
  #
  # ⚠️ There is one job for each network, and not one job for all of them. Thus a failure at one
  # service retries that service alone, and a network that already posted is never sent again.
  #
  # `SocialDraft` reads the form and makes the text of each network, `SocialDraftValidator` refuses
  # a draft that cannot go out, and `SocialPreview` makes the JSON of the preview. ⚠️ Each action
  # gives them one draft, thus the check, the preview, and the jobs all read the same text.
  class SocialController < BaseController
    # How much longer than its schedule a photo stays in Redis: the 24-hour retry window of the
    # job and an hour more. ⚠️ Without this a post that waits more than a day would find its
    # photos gone, and the job would then fail it.
    PHOTO_KEEP_MARGIN = 25.hours

    # GET /social
    #
    # ⚠️ The page renders with no account connected, and each row is then disabled. It is a draft
    # screen, thus it must be available to look at and to change before an account exists.
    #
    # `?photo=<id>` puts a photo that is in SocialPhotos in the two forms, and its alt text in the post. The
    # card editor links here with it. `?type=story` opens the Story form. `?edit=<id>` opens the draft of
    # a ScheduledPost, and the submit then replaces that post.
    def show
      return edit if params[:edit].present?

      photo = params[:photo] if SocialPhotos.new.exists?(params[:photo])
      @social = presenter(posts: posts_with_photo(photo))
      @story = StoryPresenter.new(instagram: Instagram.new, stories: stories_with_photo(photo), open: params[:type] == "story")
    end

    # POST /social
    def create
      error = SocialDraftValidator.new(draft).error
      return refuse(error) if error

      networks = networks_to_post
      return refuse(t("admin.social.errors.already_out")) if networks.empty?

      # ⚠️ One key for each post, made one time and outside the loop below. Each network gets its
      # own text, and all three must share the key of a post: Bluesky writes at that record key,
      # Mastodon sends it as its Idempotency-Key, and Threads keeps its media container below it.
      # Thus a Sidekiq retry replaces the same post and does not add a second one.
      #
      # ⚠️ The key holds the time of the post, because Bluesky dates the post from it. Thus a
      # scheduled post needs the time of its schedule, and each post of a thread needs its own
      # millisecond.
      at = draft.scheduled_at
      first_at = at || Time.now
      keys = draft.posts.each_index.map { |index| Bluesky.new_tid(first_at + (index / 1000r)) }
      keep_photos(at)

      # ⚠️ Only the first post of each network is scheduled. That job adds the job of the post
      # below it when it succeeds, thus the rest of a thread needs no time of its own.
      networks.each do |network|
        payload = draft.payload(network, keys)
        job = SocialNetwork.fetch(network).job
        at ? job.perform_at(at, payload) : job.perform_async(payload)
      end

      ScheduledDraft.save(keys.first, draft, networks: networks, at: at) if at

      redirect_to params[:replaces].present? ? root_path : social_path, status: :see_other, notice: queued_notice(networks, at)
    end

    # GET /social/preview
    #
    # The card of a link, as JSON, for the preview on the page. ⚠️ The browser cannot read another
    # site by itself: the CSP of the admin has `connect-src :self`, and another host sends no CORS
    # header. Thus this app reads it.
    #
    # `OpenGraph#fetch` caches for 15 minutes, thus a preview also warms the cache that the post
    # job reads a moment later.
    def preview
      url = params[:url].to_s.strip
      return render json: { error: t("admin.social.errors.not_a_link") }, status: :unprocessable_content unless
        OpenGraph.http_url?(url)

      render json: social_preview.card_json(url)
    end

    # POST /social/preview/text
    #
    # The draft as each connected network will receive it, as JSON. It writes nothing, it adds no
    # job, and it calls no other service.
    #
    # ⚠️ It is a POST, and the two previews beside it are GET. A draft is as much as MAX_POSTS
    # posts of 300 characters and a mention map, thus a query string is the wrong shape for it.
    def preview_text
      render json: { networks: social_preview.networks }
    end

    # GET /social/preview/image
    #
    # Proxies the picture of a card.
    #
    # ⚠️ The browser cannot load the og:image directly, because the CSP of the admin has
    # `img-src :self`. Thus this action reads it and sends it from this host.
    #
    # ⚠️ The parameter is the URL of the page, and not of the picture. Thus a caller cannot name
    # any URL for this app to get: the picture is always the one that the og: tags of that page
    # name. `Bluesky#card_image` gives the same bytes that go up as the blob.
    def preview_image
      url = params[:url].to_s.strip
      return head :unprocessable_content unless OpenGraph.http_url?(url)

      image_url = OpenGraph.new.fetch(url).image_url
      return head :not_found if image_url.blank?

      picture = Bluesky.new.card_image(image_url)
      return head :not_found if picture.nil?

      send_data picture[:body], type: picture[:content_type], disposition: "inline"
    end

    private

    # Renders the composer with the draft of a scheduled post.
    def edit
      post = ScheduledPost.find(params[:edit])
      saved = ScheduledDraft.find(params[:edit])
      return redirect_to root_path, alert: t("admin.scheduled_posts.flash.gone") if post.nil? || saved.nil?

      at = post.at.in_time_zone(TimeZoneResolver.default)
      @social = presenter(posts: saved.posts, mentions: saved.mentions, selected: saved.networks, topic: saved.topic,
                          settings: SocialSettings.new(saved.settings),
                          scheduled: true, date: at.strftime("%F"), time: at.strftime("%H:%M"), at: at, replaces: post.id)
      @story = StoryPresenter.new(instagram: Instagram.new)
      render :show
    end

    # Renders the page again with the draft. ⚠️ A redirect would lose the words that the owner wrote.
    # @param error [String]
    def refuse(error)
      @social = presenter(posts: draft.posts, mentions: draft.mention_rows,
                          selected: draft.selected_networks, scheduled: draft.scheduled?,
                          date: params[:date], time: params[:time], topic: params[:topic], settings: draft.settings,
                          replaces: params[:replaces].presence)
      @story = StoryPresenter.new(instagram: Instagram.new)
      flash.now[:alert] = error
      render :show, status: :unprocessable_content
    end

    # The networks that get a job. An edit first removes the jobs of the post that it replaces.
    #
    # ⚠️ A network whose old job is gone has the post already, thus it gets no new one. The set is empty
    # when no network is left.
    # @return [Array<String>]
    def networks_to_post
      return draft.selected_networks if params[:replaces].blank?

      saved = ScheduledDraft.find(params[:replaces])
      post = ScheduledPost.find(params[:replaces])
      return [] if saved.nil? || post.nil?

      draft.selected_networks - (saved.networks - post.withdraw)
    end

    # The draft of this request. ⚠️ It is one object for the request: refer to the ⚠️ at the top.
    def draft
      @draft ||= SocialDraft.new(params, networks: social_networks)
    end

    def social_preview
      @social_preview ||= SocialPreview.new(
        draft: draft,
        photo_path: ->(id) { social_photo_path(id) },
        image_path: ->(url) { social_preview_image_path(url: url) }
      )
    end

    # The networks that this page can post to, in a stable order.
    #
    # ⚠️ Each answer comes from Redis, and no service makes an HTTP request.
    # `StandardSite#connected?` has that same rule, and its comment gives the reason: an upstream
    # failure must not go into the path of a page load.
    #
    # ⚠️ Each key of `SocialNetwork::ALL` needs a `<key>_status` method below.
    # @return [Array<SocialPresenter::Network>]
    def social_networks
      @social_networks ||= SocialNetwork.all.map do |network|
        connected, account, notice = send(:"#{network.key}_status")
        SocialPresenter::Network.new(key: network.key, name: network.name, connected: connected,
                                    account: account, notice: notice)
      end
    end

    # Each `*_status` method gives `[connected, account, notice]`: whether the row can take a post,
    # the name of the account, and the reason for a row that cannot. A nil notice gives the default
    # "Not connected." of the view.
    def bluesky_status
      service = StandardSite.new
      [ service.connected?, service.account_label, nil ]
    end

    def mastodon_status
      service = Mastodon.new
      [ service.connected?, service.account_label, nil ]
    end

    # ⚠️ A Threads account with an expired token is connected and cannot post: `usable?` is the
    # check, and not `connected?`. Without that the job would raise for 24 hours.
    def threads_status
      service = Threads.new
      notice = t("admin.social.status.threads_expired") if service.expired?
      [ service.usable?, service.account_label, notice ]
    end

    # ⚠️ `alt_text:` is one env read, and no HTTP request, for the reason that #social_networks
    # gives.
    def presenter(**overrides)
      SocialPresenter.new(networks: social_networks, alt_text: AltText.configured?,
                          mastodon_quotes: mastodon_quotes?, **overrides)
    end

    # ⚠️ An instance that this app did not ask yet counts as one with the setting: Mastodon ignores a
    # parameter that it does not know.
    # @return [Boolean] False when the Mastodon instance has no setting for quotes.
    def mastodon_quotes?
      mastodon = Mastodon.new
      supported = mastodon.quote_policy?
      MastodonVersionJob.perform_async if supported.nil? && mastodon.connected?
      supported != false
    end

    # @param id [String, nil]
    # @return [Array<Hash>, nil] One post with that photo, or nil with no photo.
    def posts_with_photo(id)
      [ { photos: [ { id: id, alt: SocialPhotos.new.alt(id) } ] } ] if id
    end

    # The story has no framing, thus lib/story_frame.js selects the first one.
    # @param id [String, nil]
    # @return [Array<StoryDraft::Story>] One story with that photo, or none.
    def stories_with_photo(id) = id ? [ StoryDraft::Story.new(photo: id) ] : []

    # Gives each photo of the draft a TTL that outlasts the post and its retries.
    # @param at [ActiveSupport::TimeWithZone, nil] The moment of the post, or nil for now.
    def keep_photos(at)
      ids = draft.photo_ids
      return if ids.empty?

      wait = at ? at - Time.current : 0
      SocialPhotos.new.keep(ids, (wait + PHOTO_KEEP_MARGIN).to_i)
    end

    # @param networks [Array<String>] The networks that got a job.
    # @param at [ActiveSupport::TimeWithZone, nil] The moment, or nil to post now.
    def queued_notice(networks, at)
      names = draft.names_of(networks)
      return t("admin.social.flash.scheduled", networks: names, at: format_schedule(at, draft.schedule_zone)) if at

      t("admin.social.flash.sent", networks: names)
    end

    # The moment in the zone that the owner picked it in. The zone of the server would read as the
    # wrong time.
    def format_schedule(at, zone)
      Time.use_zone(zone) { at.in_time_zone.strftime("%B %-e at %-I:%M %p %Z") }
    end
  end
end
