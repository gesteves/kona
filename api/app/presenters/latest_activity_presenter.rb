# Presents one of the newest activities on the Home page.
class LatestActivityPresenter < ShareCardActivityPresenter
  # The numbers that the newest activity adds to the ones of a row.
  MORE_STATS = %w[climbing].freeze

  # @return [String] The path of the map.
  attr_reader :map_path

  # @param map_path [String]
  # @param options [Hash] The arguments of ShareCardActivityPresenter.
  def initialize(activity, map_path:, **options)
    super(activity, **options)
    @map_path = map_path
  end

  # @return [Boolean] True when the activity has GPS data. A pool swim has none.
  def map? = Array(@activity[:stream_types]).include?("latlng")

  # @return [String] For example "2:04:10, 38.6 mi, 1,210 ft".
  def stats = numbers(STATS + MORE_STATS)

  # @return [String] For example "Yesterday, 52:18, 2,900 yd".
  def summary = [ (day if start), numbers(STATS).presence ].compact.join(", ")
end
