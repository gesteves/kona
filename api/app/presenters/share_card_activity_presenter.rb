# Presents one activity in the list of the Share cards page.
class ShareCardActivityPresenter
  ICONS = { "Cycling" => "person-biking", "Running" => "person-running", "Swimming" => "person-swimming",
            ShareCardErg::ROW => "oar", ShareCardErg::SKI => "person-skiing-nordic" }.freeze

  attr_reader :path

  # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
  # @param path [String] The page of its card.
  def initialize(activity, path:)
    @activity = activity
    @path = path
  end

  def title = ShareCardData.title(@activity)

  # @return [String] The id of a Font Awesome icon.
  def icon = ICONS.fetch(sport)

  # @return [String] The sport and the time, for example "Ride, 2:00:48".
  def summary
    I18n.t("admin.share_cards.activities.summary",
           sport: I18n.t("admin.share_cards.sports.#{sport.downcase}"),
           duration: ShareCardStats.clock(ShareCardStats.seconds(@activity)))
  end

  # @return [String, nil] For example "Saturday, December 26, 2026".
  def date = ActivityMatcher.local_date(@activity)&.strftime("%A, %B %-d, %Y")

  private

  def sport = ShareCardData.sport(@activity)
end
