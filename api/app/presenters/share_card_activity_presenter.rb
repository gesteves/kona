# Presents one activity in the list of the Activities page.
class ShareCardActivityPresenter
  include DayName

  ICONS = { "Cycling" => "person-biking", "Running" => "person-running", "Swimming" => "person-swimming",
            ShareCardErg::ROW => "oar", ShareCardErg::SKI => "person-skiing-nordic" }.freeze

  # The choices of the sport filter, and the sports of each one.
  FILTERS = { "rides" => %w[Cycling], "runs" => %w[Running], "swims" => %w[Swimming], "ergs" => ShareCardErg::SPORTS }.freeze

  # The numbers of a row.
  STATS = %w[time distance].freeze

  # @return [String] The page of its card.
  attr_reader :path

  # @return [String, nil] The page of its course map.
  attr_reader :course_map_path

  # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
  # @param path [String] The page of its card.
  # @param unit [Symbol] :metric or :imperial.
  # @param saved [Boolean] True when the owner changed the card of this activity.
  # @param today [Date] Today, in the timezone of the athlete.
  # @param course_map_path [String, nil] The page of its course map. The Home page has none.
  # @param course_map_saved [Boolean] True when the owner changed that map.
  def initialize(activity, path:, unit:, saved:, today:, course_map_path: nil, course_map_saved: false)
    @activity = activity
    @path = path
    @unit = unit
    @saved = saved
    @today = today
    @course_map_path = course_map_path
    @course_map_saved = course_map_saved
  end

  def saved? = @saved

  def course_map_saved? = @course_map_saved

  # @return [Boolean] True when the activity has GPS data. A pool swim has none.
  def map? = Array(@activity[:stream_types]).include?("latlng")

  def title = ShareCardData.title(@activity)

  # @return [String] The id of a Font Awesome icon.
  def icon = ICONS.fetch(sport)

  # @return [String] For example "Ride".
  def sport_name = I18n.t("admin.share_cards.sports.#{sport.downcase}")

  # @return [String] A key of FILTERS.
  def filter = FILTERS.find { |_, sports| sports.include?(sport) }.first

  # @return [String, nil] For example "Today, 10:42 AM".
  def started
    I18n.t("admin.share_cards.latest.started", day: day, time: start.strftime("%-I:%M %p")) if start
  end

  # @return [String] For example "2:04:10, 38.6 mi".
  def stats = numbers(STATS)

  private

  def sport = ShareCardData.sport(@activity)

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
