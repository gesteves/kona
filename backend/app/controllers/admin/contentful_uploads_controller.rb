module Admin
  # The Images page: it puts one or more images into Contentful as published assets.
  #
  # Each file becomes a tile with a title and an alt text, and the submit adds one
  # `ContentfulAssetJob` for each tile. The alt text becomes `fields.description` of the asset,
  # which `web/` renders as the `alt` of an image.
  #
  # ⚠️ The tiles have no order, because an asset stands by itself. Thus this page has no grip and
  # no drag, and the photo composer of the Social page has both.
  class ContentfulUploadsController < BaseController
    include WorkerCheck

    # The most tiles of one submit. It is a guard against a runaway form, and not a limit of
    # Contentful.
    MAX_FILES = 25

    # The statuses of a record whose job runs now or ran to its end. #ingest adds no second job
    # for such a record.
    IN_HAND = %w[processing published].freeze

    # GET /contentful/uploads
    #
    # `file` is the id of a file that the app made and staged, for example a course map. The form then
    # starts with its tile.
    def index
      staged = StagedUpload.new
      @file = prepared_file(staged)
      today = Time.current.in_time_zone(TimeZoneResolver.default).to_date
      @uploads = library.all.map do |record|
        ContentfulUploadPresenter.new(record, staged: record["status"] == "failed" && staged.exists?(record["id"]), today: today)
      end
      @configured = ContentfulManagement.configured?
      @alt_text = AltText.configured?
      @worker_running = worker_running? if @uploads.any?(&:processing?)
    end

    # POST /contentful/uploads
    def create
      unless ContentfulManagement.configured?
        return redirect_to(contentful_uploads_path, status: :see_other,
                           alert: t("admin.contentful_uploads.flash.unconfigured"))
      end

      files = submitted_files
      if files.empty?
        return redirect_to(contentful_uploads_path, status: :see_other,
                           alert: t("admin.contentful_uploads.flash.no_files"))
      end
      if files.length > MAX_FILES
        return redirect_to(contentful_uploads_path, status: :see_other,
                           alert: t("admin.contentful_uploads.flash.too_many", count: MAX_FILES))
      end

      accepted, expired = ingest(files)

      redirect_to contentful_uploads_path, status: :see_other, **submit_flash(accepted, expired)
    end

    # GET /contentful/uploads/status
    #
    # The index page reads this while a file publishes. It is small, on purpose: it returns the
    # statuses, not the records, and the page reads it each few seconds.
    def status
      render json: library.statuses
    end

    # DELETE /contentful/uploads/:id
    #
    # Takes one record off the list. The asset in Contentful does not change.
    #
    # ⚠️ It refuses a record that is still processing. The job reads that record, thus a removal
    # would stop the publish with no message.
    def destroy
      record = library.find(params[:id].to_s)
      return redirect_to(contentful_uploads_path, status: :see_other) if record.nil?

      if record["status"] == "processing"
        return redirect_to(contentful_uploads_path, status: :see_other,
                           alert: t("admin.contentful_uploads.flash.still_processing", title: record["title"]))
      end

      library.delete(record["id"])
      redirect_to contentful_uploads_path, status: :see_other
    end

    # POST /contentful/uploads/:id/retry
    #
    # Starts the job of a failed file again. ⚠️ It can do so only while the staged file exists, or when
    # Contentful already has the asset: the job has no other copy of the bytes.
    def retry
      record = library.find(params[:id])
      if record && record["status"] == "failed" && (record["asset_id"].present? || StagedUpload.new.exists?(record["id"]))
        library.update(record["id"], "status" => "processing", "error" => nil)
        ContentfulAssetJob.perform_async(record["id"])
      end

      redirect_to contentful_uploads_path, status: :see_other
    end

    # GET /contentful/uploads/:id/thumbnail
    def thumbnail
      bytes = UploadThumbnail.new.fetch(params[:id])
      return head :not_found if bytes.nil?

      send_data bytes, type: "image/jpeg", disposition: "inline"
    end

    private

    def library
      @library ||= UploadLibrary.new
    end

    # @return [ContentfulUploadPresenter::File, nil] Nil with no such file, and for one that the owner already
    #   submitted.
    def prepared_file(staged)
      id = params[:file].to_s
      file = staged.fetch(id)
      ContentfulUploadPresenter::File.new(id: id, title: file[:title], alt: file[:alt]) if file && library.find(id).nil?
    end

    # The tiles of the form, in order.
    #
    # ⚠️ The form sends three flat arrays, `files[ids][]`, `files[titles][]`, and `files[alts][]`,
    # and they match by position. Thus this pairs them first and then drops a whole triple: a tile
    # whose upload is still out sends an empty id, and a drop of the id alone would move each
    # title and each alt text after it by one.
    # ⚠️ They are three arrays and not `files[][id]`. Rack makes a new hash for that shape only
    # when a key repeats, thus one field that a browser does not submit would join two tiles into
    # one, and no check would show it.
    # @return [Array<Hash>] `[{ id:, title:, alt: }, …]`
    def submitted_files
      # A form that is not ours can send `files` as a plain string.
      files = params[:files]
      return [] unless files.is_a?(ActionController::Parameters)

      ids, titles, alts = %i[ids titles alts].map { |field| Array(files[field]).map(&:to_s) }

      ids.each_with_index.filter_map do |id, index|
        next unless StagedUpload.id?(id)

        { id: id, title: titles[index].to_s.strip, alt: alts[index].to_s.strip }
      end
    end

    # Records each tile and adds its job to the queue. A tile whose staged file expired gives a
    # message and stops nothing: one stale tile in a batch must not refuse the other ones.
    #
    # ⚠️ A tile that a job already has is skipped, with no message. A browser can send the same
    # form a second time, and a second job for one file would make a second asset.
    # @return [Array(Array<String>, Array<String>)] The accepted names and the expired names.
    def ingest(files)
      staged_upload = StagedUpload.new
      accepted = []
      expired = []

      files.each do |file|
        next if IN_HAND.include?(library.find(file[:id])&.dig("status"))

        staged = staged_upload.fetch(file[:id])
        if staged.nil?
          expired << (file[:title].presence || file[:id])
          next
        end

        # The file name is the fallback title, as it is at the pick. A tile whose title the owner
        # emptied must still make an asset with a name.
        title = file[:title].presence || File.basename(staged[:file_name], ".*")
        library.stage(id: file[:id], title: title, alt: file[:alt], file_name: staged[:file_name],
                      thumbnail: UploadThumbnail.new.store(file[:id], staged[:thumbnail]))
        ContentfulAssetJob.perform_async(file[:id])
        accepted << title
      end

      [ accepted, expired ]
    end

    def submit_flash(accepted, expired)
      alert = t("admin.contentful_uploads.flash.expired", files: expired.to_sentence) if expired.any?
      return { alert: alert } if accepted.empty?

      notice = t("admin.contentful_uploads.flash.publishing", count: accepted.length,
                 files: accepted.to_sentence)
      alert ? { notice: notice, alert: alert } : { notice: notice }
    end
  end
end
