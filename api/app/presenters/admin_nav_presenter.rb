# The state that the nav of the admin shows on each page: what needs attention, the current place,
# and the status of the web site.
#
# The caller gives each value, thus the layout makes no service call.
class AdminNavPresenter
  attr_reader :quarantine_count, :apps_needing_attention, :place

  # @return [ActiveSupport::TimeWithZone, nil] The two times of the web site, which Home shows also.
  attr_reader :published_at, :scheduled_at

  # @param quarantine_count [Integer] The number of messages in the spam quarantine.
  # @param apps_needing_attention [Integer] The number of apps that are connected but do not work.
  # @param place [String, nil] The name of the stored location.
  # @param published_at [Time, nil] The time of the last deploy of the web site.
  # @param scheduled_at [Time, nil] The time of the scheduled republish.
  # @param time_zone [String] The IANA timezone of the two times on the screen.
  def initialize(quarantine_count:, apps_needing_attention:, place:, published_at:, scheduled_at:, time_zone:)
    @quarantine_count = quarantine_count.to_i
    @apps_needing_attention = apps_needing_attention.to_i
    @place = place
    @published_at = published_at&.in_time_zone(time_zone)
    @scheduled_at = scheduled_at&.in_time_zone(time_zone)
  end

  # @return [Boolean] True when Spam or Connected apps needs the owner.
  def attention?
    quarantine_count.positive? || apps_needing_attention.positive?
  end

  # @return [String, nil] One sentence for the last publish and one for the next publish, or nil
  #   when the app knows neither time.
  def site_status
    [ published_sentence, scheduled_sentence ].compact.join(" ").presence
  end

  private

  def published_sentence
    return if @published_at.nil?
    return t("published_today", time: clock(@published_at)) if @published_at.to_date == @published_at.time_zone.today

    t("published_on", date: @published_at.strftime("%B %-e"), time: clock(@published_at))
  end

  def scheduled_sentence
    t("scheduled", time: clock(@scheduled_at)) if @scheduled_at
  end

  # @return [String] For example "1:52 PM".
  def clock(time) = time.strftime("%-l:%M %p")

  # ⚠️ This class has no view context, thus it calls `I18n.t` and not the bare `t` of a view.
  def t(key, **options)
    I18n.t("admin.site_status.#{key}", **options)
  end
end
