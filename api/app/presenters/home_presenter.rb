# The admin Home page: what needs the owner, what goes out next, and what is done today. The newest
# activities are not here, because a frame of the page gets them from Intervals.icu.
#
# ⚠️ Each value comes from Redis or from the environment, and the caller gives it. Home is the
# destination of each sign-in, thus a request to another service here would put its failure in the path
# of the sign-in.
class HomePresenter
  include Rails.application.routes.url_helpers
  include DayName

  # The most characters of a scheduled post on the page.
  TEXT_LENGTH = 140

  # One thing that needs the owner.
  Alert = Data.define(:icon, :title, :text, :action, :path)

  # One library with records that publish now. The page reads `status_path` again while they do.
  Publishing = Data.define(:status_path, :rows)
  # One row of it. `ids` has each record that the row is about.
  Row = Data.define(:title, :text, :ids)

  # One thing that waits for its time. `kind` is :republish, :post, or :story, and `id` is nil for a
  # republish, because there is only one. `editable` is true when the Posts page can open it.
  Scheduled = Data.define(:kind, :id, :at, :day, :time, :title, :detail, :editable)

  # One thing that is done today.
  Done = Data.define(:at, :time, :title)

  # @param quarantine_count [Integer] The number of messages in the spam quarantine.
  # @param quarantine_expires_at [Time, nil] The time that the oldest of those messages goes away.
  # @param apps [ConnectedAppList]
  # @param uploads [Array<Hash>] The records of UploadLibrary.
  # @param tracks [Array<Hash>] The records of TrackLibrary.
  # @param posts [Array<ScheduledPost>]
  # @param republish_at [Time, nil] The time of the scheduled republish.
  # @param published_at [Time, nil] The time of the last deploy of the web site.
  # @param time_zone [String] The IANA timezone of each time on the page.
  def initialize(quarantine_count:, quarantine_expires_at:, apps:, uploads:, tracks:, posts:, republish_at:, published_at:, time_zone:)
    @quarantine_count = quarantine_count.to_i
    @quarantine_expires_at = quarantine_expires_at
    @apps = apps
    @uploads = uploads
    @tracks = tracks
    @posts = posts
    @republish_at = republish_at
    @published_at = published_at
    @now = Time.current.in_time_zone(time_zone)
  end

  # @return [Array<Alert>] It is empty when nothing needs the owner.
  def alerts
    [ *@apps.needing_attention.map { |app| app_alert(app) }, (spam_alert if @quarantine_count.positive?) ].compact
  end

  # @return [Array<Publishing>] It is empty when nothing publishes now.
  def publishing
    [ publishing_tracks, publishing_uploads ].compact
  end

  # @return [Array<Scheduled>] The next one is first.
  def scheduled
    [ republish, *@posts.map { |post| scheduled_post(post) } ].compact.sort_by(&:at)
  end

  # @return [Array<Done>] The oldest is first.
  def done_today
    [
      done(published_times(@tracks, "ready")) { |count| t("done.tracks", count: count) },
      done(published_times(@uploads, "published")) { |count| t("done.uploads", count: count) },
      done([ @published_at ].compact) { t("done.site") }
    ].compact.sort_by(&:at)
  end

  private

  def app_alert(app)
    Alert.new(icon: "triangle-exclamation", title: t("alerts.app.title", name: app.name), text: app.impact,
              action: t("alerts.app.action"), path: connected_apps_path)
  end

  def spam_alert
    Alert.new(icon: "inbox", title: t("alerts.spam.title", count: @quarantine_count), text: spam_expiry,
              action: t("alerts.spam.action"), path: spam_path)
  end

  # @return [String, nil]
  def spam_expiry
    return if @quarantine_expires_at.nil?

    days = [ ((@quarantine_expires_at - @now) / 1.day).ceil, 0 ].max
    @quarantine_count == 1 ? t("alerts.spam.only_one", count: days) : t("alerts.spam.oldest", count: days)
  end

  # @return [Publishing, nil] One row for each track, because each one has a title.
  def publishing_tracks
    tracks = processing(@tracks)
    return if tracks.empty?

    rows = tracks.map { |track| Row.new(title: track["title"], text: t("publishing.track"), ids: [ track["id"] ]) }
    Publishing.new(status_path: course_maps_status_path, rows: rows)
  end

  # @return [Publishing, nil] One row for all the images.
  def publishing_uploads
    ids = processing(@uploads).pluck("id")
    return if ids.empty?

    row = Row.new(title: t("publishing.uploads.title", count: ids.length), text: t("publishing.uploads.text"), ids: ids)
    Publishing.new(status_path: contentful_uploads_status_path, rows: [ row ])
  end

  def processing(records) = records.select { |record| record["status"] == "processing" }

  def republish
    return if @republish_at.nil?

    minutes = [ ((@republish_at - @now) / 60).ceil, 1 ].max
    schedule(:republish, nil, @republish_at, title: t("scheduled.republish.title"), detail: t("scheduled.republish.detail", count: minutes))
  end

  def scheduled_post(post)
    title = post.text.squish.truncate(TEXT_LENGTH, separator: " ").presence
    title ||= t("scheduled.#{post.story? ? "story" : "photos"}", count: post.photo_count)
    schedule(post.story? ? :story : :post, post.id, post.at, title: title, detail: post.networks.to_sentence, editable: post.editable?)
  end

  def schedule(kind, id, at, title:, detail:, editable: false)
    local = at.in_time_zone(@now.time_zone)
    Scheduled.new(kind: kind, id: id, at: at, day: day_name(local.to_date, today: @now.to_date), time: clock(local), title: title, detail: detail, editable: editable)
  end

  # @return [Array<Time>] The time that each record with that status was published.
  def published_times(records, status)
    records.select { |record| record["status"] == status }.filter_map { |record| Time.iso8601(record["published_at"].to_s) rescue nil }
  end

  # @param times [Array<Time>]
  # @yieldparam count [Integer] The number of those times that are today.
  # @yieldreturn [String]
  # @return [Done, nil] Nil when none of the times is today.
  def done(times)
    today = times.map { |time| time.in_time_zone(@now.time_zone) }.select { |time| time.to_date == @now.to_date }
    Done.new(at: today.max, time: clock(today.max), title: yield(today.size)) if today.any?
  end

  # @return [String] For example "1:52 PM".
  def clock(time) = time.strftime("%-l:%M %p")

  # ⚠️ This class has no view context, thus it calls `I18n.t` and not the bare `t` of a view.
  def t(key, **options)
    I18n.t("admin.home.show.#{key}", **options)
  end
end
