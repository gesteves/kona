# Presents one share card as the subject of its page: the state of its data, and the value and the
# presence of each control of the form.
class ShareCardPresenter
  attr_reader :id

  # @param record [Hash] The record of ShareCardStore#activity.
  # @param settings [Hash] The stored settings, or the settings of the request.
  def initialize(id:, record:, settings:)
    @id = id
    @status = record["status"]
    @error = record["error"]
    @data = record["data"]
    @settings = ShareCardSettings.new(@data, settings) if @data
  end

  def ready? = @data.present?

  def failed? = @status == "failed"

  def processing? = !ready? && !failed?

  # @return [String] The name of the page: the title of the card, or a general name before the data.
  def page_title = ready? ? setting("title") : I18n.t("admin.pages.share_cards")

  def error = I18n.t("admin.share_cards.errors.#{@error}")

  def setting(key) = @settings[key]

  # @return [Boolean] True when the card shows the logo and the stats only.
  def stats_only? = @settings.stats_only?

  # @return [Boolean] True when Claude can write a summary of the planned workout.
  def summary? = @data["planned"].present? && ActivityDescription::Llm.configured?

  def map? = @data["route"].any?

  # @return [Boolean] True when the owner can select the style of the map. Zwift has one map only.
  def map_style? = map? && @data["world"].nil?

  # @return [Array<String>] The keys of the stats that the activity has.
  def stats = ShareCardStats::KEYS & @data["stats"].keys

  # @return [Array<String>] The kinds of the charts that the activity has.
  def charts = @data["charts"].pluck("kind")

  # @param group [String] "stats" or "charts".
  # @return [String] The name of the switch of a stat or of a chart.
  def choice_label(group, key)
    key = "stroke_rate" if key == "cadence" && ShareCardErg::SPORTS.include?(@data["sport"])
    I18n.t("admin.share_cards.#{group}.#{key}")
  end

  # @return [String] The unit of the hidden distance.
  def distance_unit = @data["unit"] == "imperial" ? "ft" : "m"
end
