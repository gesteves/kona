require "time"

# Presents one GPX track that a user uploaded, as a row on the Course maps index and as the subject of
# the editor.
#
# The caller gives each path, thus the view uses no route helper and this presenter uses no Rails
# URL code.
class MapTrackPresenter
  include DayName

  # The icon of each sport. Each key matches the sport of the GPX file, as in GpxTrack::SPORT_ICONS.
  ICONS = { /swim/i => "person-swimming", /cycling|biking/i => "person-biking", /running/i => "person-running" }.freeze

  # The maximum of a slider of the frame. ⚠️ The server permits more, and a stored value above this makes
  # the slider longer. Refer to #slider_max.
  SLIDER_MAX = { "padding" => 160, "margin" => 10 }.freeze

  attr_reader :id, :title, :activity_type, :error,
    :show_path, :preview_path, :download_path, :delete_path, :reset_path

  # @param record [Hash] One TrackLibrary record.
  # @param preview_path [String] The preview image, through the proxy.
  # @param download_path [String] The full-size download, through the proxy.
  # @param today [Date] Today, in the timezone of the page.
  def initialize(record:, show_path:, preview_path:, download_path:, delete_path:, reset_path:, today:)
    @id = record["id"].to_s
    @title = record["title"].to_s
    @activity_type = record["activity_type"].to_s
    @status = record["status"].to_s
    @error = record["error"].presence
    @uploaded_at = record["uploaded_at"].to_s
    @failed_at = record["failed_at"].to_s
    @distance = record["distance"]
    @imperial = record["distance_unit"] == "imperial"
    @settings = record["settings"] || {}
    @reset_path = reset_path
    @today = today
    @show_path = show_path
    @preview_path = preview_path
    @download_path = download_path
    @delete_path = delete_path
  end

  # @return [String] "processing", "ready", or "failed".
  def status
    TrackLibrary::STATUSES.include?(@status) ? @status : "processing"
  end

  # @return [Boolean] True if Mapbox still publishes the tileset of this track.
  def processing? = status == "processing"

  # @return [Boolean] True if the code can render this track.
  def ready? = status == "ready"

  # @return [Boolean] True if the publish stopped after the last attempt.
  def failed? = status == "failed"

  # @return [String] The id of a Font Awesome icon.
  def icon = ICONS.find { |pattern, _| @activity_type.match?(pattern) }&.last || "route"

  # The quiet line of a row. A record can have no distance and no date of the failure.
  # @return [String] For example "13.1 mi, uploaded October 10".
  def details
    return failure if failed?

    uploaded = day(@uploaded_at)
    key = [ uploaded == @today ? "today" : "on_date", ("distance" if distance) ].compact.join("_")
    return distance.to_s if uploaded.nil?

    I18n.t("admin.course_maps.details.#{key}", distance: distance, date: calendar_day(uploaded, today: @today))
  end

  # @param prefix [String] "padding" or "margin".
  # @return [Integer] The maximum of the sliders of that setting, which each stored value must fit.
  def slider_max(prefix)
    [ SLIDER_MAX.fetch(prefix), *StaticMap::SIDES.map { |side| setting("#{prefix}_#{side}").to_f.ceil } ].max
  end

  # The render settings. Each key that is absent gets its default value, because an old record
  # must still render.
  #
  # A "custom" style that is in fact a Mapbox preset belongs in the dropdown, and not in the
  # override box. Thus a record that holds a preset in `style_url` moves it at the read.
  # @return [Hash]
  def settings
    return @merged_settings if defined?(@merged_settings)

    merged = StaticMap.defaults_for(nil).merge(@settings)
    if StaticMap::STYLE_PRESETS.key?(merged["style_url"])
      merged = merged.merge("style_preset" => merged["style_url"], "style_url" => "")
    end
    @merged_settings = merged
  end

  def setting(key) = settings[key]

  # @return [String] The DOM id of the delete-confirmation dialog of this track.
  def dialog_id = "map-delete-#{@id}"

  private

  def failure
    failed = day(@failed_at)
    return I18n.t("admin.course_maps.details.failed") if failed.nil?

    I18n.t("admin.course_maps.details.failed_on", date: calendar_day(failed, today: @today))
  end

  # @return [String, nil] For example "13.1 mi".
  def distance
    return if @distance.blank?

    @imperial ? format("%.1f mi", @distance / ShareCardStats::METERS_PER_MILE) : format("%.1f km", @distance / 1000.0)
  end

  # @param time [String] A time in ISO 8601.
  # @return [Date, nil] Its day, in the timezone of the page.
  def day(time)
    Time.iso8601(time).in_time_zone(TimeZoneResolver.default).to_date
  rescue ArgumentError
    nil
  end
end
