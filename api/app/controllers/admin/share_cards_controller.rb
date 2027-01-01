module Admin
  # Makes the share cards: an image of one activity for social media, in some aspect ratios.
  # The owner selects an activity of Intervals.icu, changes the card with a live preview, and saves
  # the image.
  class ShareCardsController < BaseController
    include WorkerCheck

    # The days in one page of the list.
    WINDOW_DAYS = 14

    # The activities on the Home page.
    LATEST_COUNT = 4

    # A failure of Intervals.icu, which a frame shows as a message.
    UPSTREAM_ERRORS = [ ApplicationService::HttpError, HTTParty::Error, SocketError, SystemCallError, Timeout::Error ].freeze

    MAX_SEARCH_LENGTH = 200

    # The page of an activity on Intervals.icu, with or without a scheme and a tab at its end.
    ACTIVITY_URL = %r{\bintervals\.icu/activities/(i?\d+)}i

    # The time that a request waits for the worker to render, and the time between two checks.
    # ⚠️ The wait holds a Puma thread, and it must end before the 20-second rack-timeout.
    RENDER_WAIT = 12
    RENDER_CHECK = 0.1

    # The limits of the call to Claude in #summary, for the same rack-timeout.
    SUMMARY_LIMITS = { timeout: 15, max_retries: 0 }.freeze

    # The key that the form of a story carries, and how long it stays spent.
    STORY_KEY = /\A\h{32}\z/
    STORY_LOCK_TTL = 1.day.to_i

    # GET /share-cards
    #
    # ⚠️ It makes no request to Intervals.icu. The frame of the page gets the list from #activities.
    def index
      @search = search_param
      @activities_path = share_card_activities_path(before: before_param, q: @search)
    end

    # GET /share-cards/activities
    def activities
      @search = search_param
      found = @search ? search(@search) : page_of_activities
      @activities = supported(found).map { |activity| ShareCardActivityPresenter.new(activity, path: share_card_path(activity[:id])) }
      render layout: false
    rescue *UPSTREAM_ERRORS => e
      Rails.logger.error("Share cards: no activities (#{e.class}: #{e.message})")
      render :activities_failed, layout: false
    end

    # GET /share-cards/latest
    #
    # The newest activities, for a frame of the Home page.
    def latest
      intervals = Intervals.new
      today = Time.current.in_time_zone(TimeZoneResolver.default).to_date
      found = intervals.activities!(oldest: today - (WINDOW_DAYS - 1), newest: today + 1)
      unit = intervals.distance_unit
      @activities = supported(found).first(LATEST_COUNT).map do |activity|
        id = activity[:id]
        LatestActivityPresenter.new(activity, path: share_card_path(id), map_path: share_card_thumbnail_path(id),
                                    unit: unit, saved: store.saved?(id), today: today)
      end
      render layout: false
    rescue *UPSTREAM_ERRORS => e
      Rails.logger.error("Home: no activities (#{e.class}: #{e.message})")
      render :latest_failed, layout: false
    end

    # GET /share-cards/:id
    #
    # The first visit starts the job that gets the activity, and the page then waits for it. The
    # settings in the query string replace the stored settings, thus the page works with no JavaScript.
    def show
      ShareCardJob.perform_async(id) if store.claim(id)

      @card = ShareCardPresenter.new(id: id, record: store.activity(id), settings: settings_params || store.settings(id))
      @query = settings_params ? { settings: settings_params } : {}
      @worker_running = worker_running? if @card.processing?
      instagram = Instagram.new
      @instagram_account = instagram.account_label if instagram.usable?
    end

    # PATCH /share-cards/:id
    #
    # Saves the settings. The preview controller calls this, and not a form submission.
    def update
      data = store.data(id)
      return head :not_found if data.nil?

      settings = ShareCardSettings.new(data, settings_params)
      before = ShareCardSettings.new(data, store.settings(id))
      # Only a new choice counts. An edit of the title of an old card must not bring its style back.
      selected = ShareCardStore::LAST_SETTINGS.reject { |key| settings[key] == before[key] }
      store.remember(settings.to_h.slice(*selected)) if selected.any?
      store.save_settings(id, settings.changes)
      head :no_content
    end

    # GET /share-cards/:id/status
    def status
      render json: { id => store.activity(id)["status"].to_s }
    end

    # POST /share-cards/:id/reload
    #
    # Gets the activity again after a failure. The settings of the owner and the workout summary stay.
    def reload
      store.forget(id)
      redirect_to share_card_path(id), status: :see_other
    end

    # POST /share-cards/:id/reset
    #
    # Gets the activity again and removes the changes of the owner. The page asks for a confirmation.
    def reset
      store.reset(id)
      redirect_to share_card_path(id), status: :see_other
    end

    # POST /share-cards/:id/summary
    #
    # Lets Claude write the workout summary again, and answers `{ summary }` or `{ error }`.
    def summary
      data = store.data(id)
      return head :not_found if data.nil?

      summary = write_summary(data["planned"])
      return render(json: { error: t("admin.share_cards.summary.failed") }, status: :bad_gateway) if summary.nil?

      store.save_summary(id, summary)
      store.save_settings(id, store.settings(id).except("subtitle"))
      store.ready(id, data.merge("subtitle" => summary))
      render json: { summary: summary }
    end

    # GET /share-cards/:id/preview/:format_name
    #
    # The PNG of one card. The worker makes it, and this waits for it. The owner saves this image from the
    # page, thus it has a file name. A failure gives a status and not a redirect, because an <img> gets this.
    def preview
      data = store.data(id)
      return head :not_found if data.nil?

      format = params[:format_name]
      settings = card_settings(data)
      image = wait_for_image(data, settings, format)
      return head(image == :failed ? :bad_gateway : :gateway_timeout) unless image.is_a?(String)

      name = settings["title"].parameterize.presence || id
      send_data image, type: "image/png", disposition: "inline", filename: "#{name}-#{format}.png"
    end

    # GET /share-cards/:id/map/:format_name
    #
    # The map of the card with more map around it, which the page moves while the owner drags. It gives
    # an error for a card with no map.
    def map
      data = store.data(id)
      return head :not_found if data.nil?

      image = wait_for_image(data, card_settings(data), params[:format_name], part: "map")
      return head(image == :failed ? :bad_gateway : :gateway_timeout) unless image.is_a?(String)

      send_data image, type: "image/jpeg", disposition: "inline"
    end

    # GET /share-cards/:id/thumbnail
    #
    # The map of an activity, for the Home page. The worker makes it one time, and this waits for it.
    def thumbnail
      image = wait_for_thumbnail
      return head(image == :failed ? :not_found : :gateway_timeout) unless image.is_a?(String)

      send_data image, type: "image/jpeg", disposition: "inline"
    end

    # POST /share-cards/:id/post/:format_name
    #
    # Puts the card and its alt text in a new draft on the Social media page. It posts nothing.
    def compose
      with_photo(params[:format_name]) do |photo|
        redirect_to social_path(photo: photo), status: :see_other
      end
    end

    # POST /share-cards/:id/story
    #
    # Posts the 9:16 card to the Instagram story. The page asks for a confirmation.
    #
    # ⚠️ The key of the form is good for one story, thus a double click posts one. The page gets a new
    # key at each load, thus the owner can post the card again on purpose.
    def story
      key = params[:key].to_s
      return head :unprocessable_content unless key.match?(STORY_KEY)
      return redirect_to(share_card_path(id), status: :see_other, alert: t("admin.share_cards.show.story_disconnected")) unless Instagram.new.usable?

      with_photo("story") do |photo|
        InstagramStoryJob.perform_async(photo, key) if $redis.set("instagram:story:#{key}", "1", nx: true, ex: STORY_LOCK_TTL)
        redirect_to share_card_path(id), status: :see_other, notice: t("admin.share_cards.show.story_sent")
      end
    end

    private

    # @return [ShareCardSettings] The settings of the request, or the stored ones.
    def card_settings(data) = ShareCardSettings.new(data, settings_params || store.settings(id))

    # Makes the photo of a card, or sends the owner back to the page with a message when there is no image.
    # @yieldparam photo [String] The id in SocialPhotos.
    def with_photo(format)
      data = store.data(id)
      return redirect_to(share_card_path(id), status: :see_other) if data.nil?

      settings = card_settings(data)
      image = wait_for_image(data, settings, format)
      return redirect_to(share_card_path(id), status: :see_other, alert: t("admin.share_cards.show.render_failed")) unless image.is_a?(String)

      # The alt text must not name a map that this format does not have.
      yield store_photo(image, ShareCardAltText.build(data, ShareCardSettings.new(data, settings.for_format(format))))
    end

    # Makes the JPEG that the social networks take.
    # @return [String] The id in SocialPhotos.
    def store_photo(png, alt)
      Tempfile.create([ "share-card", ".png" ], binmode: true) do |file|
        file.write(png)
        file.flush
        photo = PhotoBlob.prepare(file.path)
        SocialPhotos.new.store(image: photo[:bytes], width: photo[:width], height: photo[:height], alt: alt)
      end
    end

    def store = @store ||= ShareCardStore.new

    def id = params[:id]

    # @param activities [Array<Hash>]
    # @return [Array<Hash>] The ones that a card supports, with the newest first.
    def supported(activities)
      activities.select { |activity| ShareCardData.supported?(activity) }
                .sort_by { |activity| activity[:start_date_local].to_s }.reverse
    end

    # @return [String, nil] The text to find, from the query string.
    def search_param = params[:q].to_s.scrub.squish.first(MAX_SEARCH_LENGTH).presence

    # Gets the activities of the 14 days in the query string, and sets the links to the other pages.
    # @return [Array<Hash>]
    def page_of_activities
      newest = before_param || Date.tomorrow
      oldest = newest - (WINDOW_DAYS - 1)
      @older_path = share_cards_path(before: oldest - 1)
      @newer_path = newer_path(newest) if before_param
      Intervals.new.activities!(oldest: oldest, newest: newest)
    end

    # Finds activities by a part of the title, by the full id, or by the Intervals.icu URL.
    # @return [Array<Hash>]
    def search(text)
      intervals = Intervals.new
      url_id = text[ACTIVITY_URL, 1]
      return [ find_by_id(intervals, url_id.downcase) ].compact if url_id

      number = text[/\Ai?(\d+)\z/i, 1]
      # An id has an "i" at its start, but the oldest activities have only the number.
      by_id = number ? [ "i#{number}", number ].filter_map { |id| find_by_id(intervals, id) } : []
      (by_id + intervals.search_activities!(text)).uniq { |activity| activity[:id] }
    end

    # @return [Hash, nil] Nil when there is no activity with this id, or when it is not the owner's.
    def find_by_id(intervals, id)
      intervals.activity!(id)
    rescue ApplicationService::HttpError => e
      raise unless [ 403, 404 ].include?(e.status)
    end

    # @return [Date, nil] The last day of the list, from the query string.
    def before_param
      Date.iso8601(params[:before].to_s)
    rescue Date::Error
      nil
    end

    # @return [String] The list after this one. The newest list has no parameter, thus it stays correct
    #   on a later day.
    def newer_path(newest)
      newer = newest + WINDOW_DAYS
      newer > Date.current ? share_cards_path : share_cards_path(before: newer)
    end

    # @return [Hash, nil] The settings of the request, or nil with none.
    def settings_params
      raw = params[:settings]
      raw.permit(*(ShareCardSettings::KEYS - ShareCardSettings::LISTS), **ShareCardSettings::LISTS.to_h { |key| [ key, [] ] }).to_h if raw.is_a?(ActionController::Parameters)
    end

    # @return [String, nil] Nil when Claude gives no summary.
    def write_summary(planned)
      ActivityDescription::Llm.planned_summary(planned, limits: SUMMARY_LIMITS)
    rescue StandardError => e
      ErrorReporter.report_upstream(e, service: "ShareCard", context: "share card summary")
      nil
    end

    # ⚠️ The wait ends when the page asks for a different image of the same format. Puma has three
    # threads, and without this some fast edits would hold all of them, and the widgets of the public
    # site would wait too.
    #
    # @param part [String] "card", or "map" for the map only.
    # @return [String, Symbol, nil] The image, :failed, or nil when the worker gives no answer in
    #   RENDER_WAIT seconds.
    def wait_for_image(data, settings, format, part: "card")
      slot = part == "card" ? format : "#{format}-#{part}"
      values = settings.for_format(format)
      key = store.image_key(data, values, slot)
      store.want_image(id, slot, key)
      image = store.image(key)
      return image if image

      ShareCardRenderJob.perform_async(id, format, values, key, slot, part)
      deadline = monotonic + RENDER_WAIT
      until (image = store.image(key)) || monotonic > deadline || !store.image_wanted?(id, slot, key)
        sleep RENDER_CHECK
      end
      image
    end

    # @return [String, Symbol, nil] The image, :failed, or nil with no answer in RENDER_WAIT seconds.
    def wait_for_thumbnail
      image = store.thumbnail(id)
      return image if image

      ActivityMapJob.perform_async(id)
      deadline = monotonic + RENDER_WAIT
      sleep RENDER_CHECK until (image = store.thumbnail(id)) || monotonic > deadline
      image
    end

    def monotonic = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end
end
