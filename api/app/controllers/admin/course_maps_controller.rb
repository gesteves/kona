module Admin
  # Makes the map of the course of one activity: an image with the route and no text. The owner frames the
  # map with a live preview, and downloads it or puts it on the Images page.
  class CourseMapsController < BaseController
    include WorkerCheck
    include RenderWait

    # The seconds of the two waits of #draft, one after the other. ⚠️ The second one applies to the connection
    # and again to the answer, and the sum must stay below the 20-second rack-timeout.
    DRAFT_WAIT = 8
    UPLOAD_TIMEOUT = 5

    # GET /share-cards/:id/course-map
    #
    # The first visit starts the job that gets the route, and the page then waits for it. The settings in
    # the query string replace the stored settings, thus the page works with no JavaScript.
    def show
      CourseMapJob.perform_async(id) if store.claim(id)

      @map = CourseMapPresenter.new(id: id, record: store.activity(id), settings: settings_params || store.settings(id))
      @query = settings_params ? { settings: settings_params } : {}
      @worker_running = worker_running? if @map.processing?
    end

    # PATCH /share-cards/:id/course-map
    #
    # Saves the settings. The preview controller calls this, and not a form submission.
    def update
      return head :not_found if store.data(id).nil?

      store.save_settings(id, CourseMapSettings.new(settings_params).changes)
      head :no_content
    end

    # GET /share-cards/:id/course-map/status
    def status
      render json: { id => store.activity(id)["status"].to_s }
    end

    # POST /share-cards/:id/course-map/reload
    #
    # Gets the activity again after a failure. The settings of the owner stay.
    def reload
      store.forget(id)
      redirect_to course_map_path(id), status: :see_other
    end

    # GET /share-cards/:id/course-map/preview/:shape
    def preview = send_render("preview")

    # GET /share-cards/:id/course-map/layer/:shape
    #
    # The map with more map around it, which the page moves while the owner drags.
    def layer = send_render("layer")

    # POST /share-cards/:id/course-map/download
    #
    # The PNG in its full size. ⚠️ It is a form and not a link, because a failure must show the editor again
    # with a message, and a link with `download` would save that page as a file.
    def download
      with_export do |png, data, _|
        send_data png, type: "image/png", disposition: "attachment", filename: file_name(data)
      end
    end

    # POST /share-cards/:id/course-map/draft
    #
    # Puts the PNG on the Images page, with its title and its alt text. ⚠️ It publishes nothing: an Upload of
    # Contentful that no asset uses goes away after 24 hours.
    def draft
      return redirect_to(course_map_path(id), status: :see_other, alert: t("admin.contentful_uploads.flash.unconfigured")) unless ContentfulManagement.configured?

      with_export(limit: DRAFT_WAIT) do |png, data, settings|
        redirect_to contentful_uploads_path(file: stage(png, data, settings)), status: :see_other
      rescue StandardError => e
        ErrorReporter.report_upstream(e, service: "ContentfulManagement", context: "course map upload")
        redirect_to course_map_path(id), status: :see_other, alert: t("admin.contentful_uploads.files.upload_refused")
      end
    end

    private

    def store = @store ||= CourseMapStore.new

    def id = params[:id]

    # @return [CourseMapSettings] The settings of the request, or the stored ones.
    def map_settings = CourseMapSettings.new(settings_params || store.settings(id))

    # @return [Hash, nil] The settings of the request, or nil with none.
    def settings_params
      raw = params[:settings]
      raw.permit(*CourseMapSettings::KEYS).to_h if raw.is_a?(ActionController::Parameters)
    end

    # Sends an image for the page. A failure gives a status and not a redirect, because an <img> gets this.
    def send_render(part)
      data = store.data(id)
      return head :not_found if data.nil?

      image = wait_for_image(data, map_settings, params[:shape], part)
      return head(image == :failed ? :bad_gateway : :gateway_timeout) unless image.is_a?(String)

      send_data image, type: "image/jpeg", disposition: "inline"
    end

    # Makes the PNG of the current shape, or sends the owner back to the page with a message.
    # @param limit [Numeric] The most seconds to wait.
    # @yieldparam png [String]
    # @yieldparam data [Hash]
    # @yieldparam settings [CourseMapSettings]
    def with_export(limit: RENDER_WAIT)
      data = store.data(id)
      return redirect_to(course_map_path(id), status: :see_other) if data.nil?

      settings = map_settings
      png = wait_for_image(data, settings, settings["shape"], "export", limit: limit)
      return redirect_to(course_map_path(id), status: :see_other, alert: t("admin.share_cards.show.render_failed")) unless png.is_a?(String)

      yield png, data, settings
    end

    # Sends the PNG to Contentful, and keeps the tile of the Images page.
    # @return [String] The id in StagedUpload.
    def stage(png, data, settings)
      Tempfile.create([ "course-map", ".png" ], binmode: true) do |file|
        file.write(png)
        file.flush
        thumbnail = PhotoBlob.thumbnail(file.path)
        upload_id = ContentfulManagement.new.create_upload(file.path, timeout: UPLOAD_TIMEOUT)
        raise "Contentful gave no upload id" if upload_id.blank?

        StagedUpload.new.store(thumbnail: thumbnail[:bytes], upload_id: upload_id, file_name: file_name(data), content_type: "image/png",
                               width: thumbnail[:width], height: thumbnail[:height],
                               title: CourseMapText.title(data), alt: CourseMapText.alt(data, settings))
      end
    end

    def file_name(data) = "#{CourseMapText.title(data).parameterize}.png"

    # @param part [String] "preview", "layer", or "export".
    # @return [String, Symbol, nil] The image, :failed, or nil when the worker gives no answer.
    def wait_for_image(data, settings, shape, part, limit: RENDER_WAIT)
      slot = "#{shape}-#{part}"
      values = settings.for_shape(shape)
      key = store.image_key(data, values, slot)
      store.want_image(id, slot, key)
      image = store.image(key)
      return image if image

      CourseMapRenderJob.perform_async(id, shape, values, key, slot, part)
      wait_for_render(limit: limit, wanted: -> { store.image_wanted?(id, slot, key) }) { store.image(key) }
    end
  end
end
