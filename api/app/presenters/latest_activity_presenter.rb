# Presents one of the newest activities on the Home page.
class LatestActivityPresenter < ShareCardActivityPresenter
  include DayName

  # The numbers of a row, and the ones that the newest activity adds.
  STATS = %w[time distance].freeze
  MORE_STATS = %w[climbing].freeze

  # @return [String] The path of the map.
  attr_reader :map_path

  # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
  # @param path [String] The page of its card.
  # @param map_path [String]
  # @param unit [Symbol] :metric or :imperial.
  # @param saved [Boolean] True when the owner changed the card of this activity.
  # @param today [Date] Today, in the timezone of the athlete.
  def initialize(activity, path:, map_path:, unit:, saved:, today:)
    super(activity, path: path)
    @map_path = map_path
    @unit = unit
    @saved = saved
    @today = today
  end

  def saved? = @saved

  # @return [Boolean] True when the activity has GPS data. A pool swim has none.
  def map? = Array(@activity[:stream_types]).include?("latlng")

  # @return [String] For example "Ride".
  def sport_name = I18n.t("admin.share_cards.sports.#{sport.downcase}")

  # @return [String, nil] For example "Today, 10:42 AM".
  def started
    I18n.t("admin.share_cards.latest.started", day: day, time: start.strftime("%-I:%M %p")) if start
  end

  # @return [String] For example "2:04:10, 38.6 mi, 1,210 ft".
  def stats = numbers(STATS + MORE_STATS)

  # @return [String] For example "Yesterday, 52:18, 2,900 yd".
  def summary = [ (day if start), numbers(STATS).presence ].compact.join(", ")

  private

  def day = day_name(start.to_date, today: @today)

  # ⚠️ The value is already in the time of the athlete and has no zone. The "Z" stops a conversion.
  # @return [Time, nil]
  def start
    @start ||= Time.iso8601("#{@activity[:start_date_local].to_s[0, 19]}Z")
  rescue ArgumentError
    nil
  end

  # An indoor ride climbs zero, which says nothing.
  def numbers(keys)
    @stats ||= ShareCardStats.build(@activity, sport: sport, unit: @unit)
    @stats.values_at(*keys).compact.reject { |value, _| value == "0" }.map { |stat| stat.compact.join(" ") }.join(", ")
  end
end
