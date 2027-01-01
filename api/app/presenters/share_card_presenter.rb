# Presents one share card as the subject of its page: the state of its data, and the value and the
# presence of each control of the form.
class ShareCardPresenter
  # One row of the stats or of the charts. `value` is nil for a chart. `on` is true when the card shows
  # it, and `disabled` is true when the card has no space for it.
  Choice = Data.define(:key, :name, :value, :on, :disabled)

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

  # @return [Boolean] True when the activity has a chart.
  def charts? = @data["charts"].any?

  # @return [Array<Choice>] The stats that the activity has: the ones on the card first, in their order.
  def stats
    choices("stats", ShareCardStats::KEYS & @data["stats"].keys, max: (ShareCardStats::COUNT unless stats_only?)) do |key|
      @data["stats"][key].compact.join(" ")
    end
  end

  # @return [Array<Choice>] The charts that the activity has, in the same order.
  def charts = choices("charts", @data["charts"].pluck("kind"), max: ShareCardCharts::COUNT)

  # @return [String] The unit of the hidden distance.
  def distance_unit = @data["unit"] == "imperial" ? "ft" : "m"

  private

  # @param group [String] "stats" or "charts".
  # @param max [Integer, nil] Nil for no maximum.
  # @yieldreturn [String] The value of a key.
  def choices(group, keys, max:)
    on = setting(group)
    full = max.present? && on.size >= max
    (on + (keys - on)).map do |key|
      Choice.new(key: key, name: choice_name(group, key), value: (yield key if block_given?), on: on.include?(key), disabled: full && on.exclude?(key))
    end
  end

  def choice_name(group, key)
    key = "stroke_rate" if key == "cadence" && ShareCardErg::SPORTS.include?(@data["sport"])
    I18n.t("admin.share_cards.#{group}.#{key}")
  end
end
