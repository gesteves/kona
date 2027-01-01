module ActivityDescription
  # Functions that make the blocks of the description and put them together, and the code that
  # corrects the activity name. The layout: a headline that the user writes, which is optional and
  # which the code keeps with no change and never makes, goes above a group of stat lines. Each
  # stat line starts with an emoji, in this order: the lines of Zwift, the planned summary (🗓️), the weather, the water temperature (💧), the power (⚡️), the heat (🌡️), and the Whoop
  # strain (🔥). There is no I/O here: the generator collects the data and gives it to these
  # functions.
  module Composer
    # The emoji that start each stat line, with no U+FE0F. ⚠️ Only these mark a line that the code
    # wrote, thus a line that the owner starts with another emoji, for example "🏅 New PR", stays.
    # The set holds the emoji of each condition, the hot, cold, and moon-phase emoji of Weather, and
    # each weather emoji that the LLM selected in older descriptions.
    VARIATION_SELECTOR = "\uFE0F".freeze
    STAT_EMOJIS = (
      %w[🗓️ 💧 ⚡️ 🌡️ 🔥 ☀️ 🌤️ ⛅ 🌥️ ☁️ 🌦️ 🌧️ ⛈️ 🌩️ 🌨️ ❄️ 🌬️ 🌫️ 🌪️ 🌙] +
      CONDITIONS.values.flat_map { |condition| Array(condition[:emoji].is_a?(Hash) ? condition[:emoji].values : condition[:emoji]) } +
      Weather::MOON_EMOJI.values + [ Weather::HOT_EMOJI, Weather::COLD_EMOJI ]
    ).compact.map { |emoji| emoji.delete(VARIATION_SELECTOR) }.uniq.freeze

    # The start of a line that Zwift writes in the description, for example
    # "🗺️ Waisted 8 in Watopia" or "🎉 Leveled up today". ⚠️ It is each emoji and not a list:
    # Zwift adds more lines, for example a critical power PR and an FTP increase, and does not
    # publish their emoji. Thus a line that the owner starts with an emoji also moves.
    ZWIFT_LINE = /\A\p{Extended_Pictographic}/

    # The line of Zwift with the route and the world.
    ZWIFT_MAP_LINE = /\A🗺\uFE0F?\s*(?<location>\S.* in \S.*)\z/

    # Rouvy gives each upload the name "ROUVY - <route> - <YYYY-MM-DD>".
    ROUVY_PREFIX = /\AROUVY\b/
    ROUVY_TRAILING_DATE = /\s*[-–—]\s*\d{4}-\d{2}-\d{2}\z/

    # Zwift gives a run or a ride of an Intervals.icu workout the name "Zwift - Intervals icu: <workout>".
    INTERVALS_PREFIX = /\A(?<app>Zwift - )?Intervals[. ]icu: */

    module_function

    # Makes the final description: the headline that the code keeps, with a blank line below it,
    # then the emoji stat lines with one newline between them. That gives a block of stat lines,
    # and not paragraphs.
    # @return [String] It is empty when there is no content.
    def compose(headline: nil, zwift: nil, planned: nil, weather: nil, water_temp: nil, power: nil, heat: nil, whoop: nil)
      blocks = []
      blocks << zwift if zwift.present?
      blocks << "🗓️ #{planned}" if planned.present?
      blocks << weather if weather.present?
      blocks << water_temp if water_temp.present?
      blocks << power if power.present?
      blocks << heat if heat.present?
      blocks << whoop if whoop.present?

      stat_section = blocks.join("\n")

      return "#{headline}\n\n#{stat_section}" if headline.present? && stat_section.present?
      return headline.to_s if headline.present?

      stat_section
    end

    # Gets the headline that the user wrote from a description: each line that is not one of the
    # stat lines with an emoji. It joins them again, thus text with more than one paragraph stays
    # the same, and a group of blank lines becomes one blank line. It gives nil when only the stat
    # lines stay.
    # @param zwift [Boolean] True to remove the lines of Zwift too. Refer to #zwift_lines.
    def headline(description, zwift: false)
      return if description.blank?

      kept = description.split("\n", -1).map(&:strip).filter_map do |line|
        next "" if line.empty? # preserve paragraph boundaries; trailing blanks fall to strip

        stat_line?(line) || (zwift && zwift_line?(line)) ? nil : line
      end

      kept.join("\n").gsub(/\n{3,}/, "\n\n").strip.presence
    end

    # @return [String, nil] The words of the 🗓️ line in a description, with no emoji.
    def planned_summary(description)
      line = description.to_s.split("\n").map { |text| text.delete(VARIATION_SELECTOR).strip }.find { |text| text.start_with?("🗓") }
      line&.delete_prefix("🗓")&.strip.presence
    end

    # Corrects an activity name that an app makes. Each other name stays the same.
    #
    # - Rouvy: "ROUVY" becomes "Rouvy", and the code removes a date at the end with its hyphen.
    # - Intervals.icu: "Zwift - Intervals icu: Long Run" becomes "Zwift - Long Run".
    #
    # ⚠️ The date goes only from the name with the uppercase text at the start. Thus the code never cuts
    # a title that a person writes and that ends with a date.
    # @return [String, nil] Nil when the name is blank.
    def clean_name(name)
      return if name.blank?
      return name.sub(INTERVALS_PREFIX, '\k<app>').strip if name.match?(INTERVALS_PREFIX)
      return name unless name.match?(ROUVY_PREFIX)

      name.sub(ROUVY_PREFIX, "Rouvy").sub(ROUVY_TRAILING_DATE, "").strip
    end

    # The cycling power line, for example "⚡️ Avg 200 W · NP 210 W · IF 0.71 · TSS 98".
    # With some data absent, the line has only the fields that are available. It is nil when the
    # activity is not a bike ride, or when it has no power fields.
    # @param activity [Hash] The raw Intervals.icu activity, with symbol keys.
    def power_block(activity)
      return unless ActivityMatcher.normalize_type(activity[:type]) == "Cycling"

      average = activity[:icu_average_watts] || activity[:average_watts]
      normalized = activity[:icu_weighted_avg_watts] || activity[:weighted_avg_watts]
      intensity = activity[:icu_intensity]
      tss = activity[:icu_training_load]

      parts = []
      parts << "Avg #{average.round} W" if average.present?
      parts << "NP #{normalized.round} W" if normalized.present?
      parts << "IF #{format('%.2f', intensity / 100.0)}" unless intensity.nil?
      parts << "TSS #{tss}" unless tss.nil?
      return if parts.empty?

      "⚡️ #{parts.join(' · ')}"
    end

    # The CORE heat line: the heat-adaptation score of the day, when it is more than zero. The
    # generator omits it for each sport outside Generator::HEAT_SPORTS. For example,
    # "🌡️ 72% heat adapted".
    def heat_block(heat_adaptation_score:)
      return unless heat_adaptation_score.is_a?(Numeric) && heat_adaptation_score.finite?
      return unless heat_adaptation_score.round.positive?

      "🌡️ #{heat_adaptation_score.round}% heat adapted"
    end

    # The Whoop strain line, for example "🔥 12.4 Whoop Strain". The code omits it for a swim.
    def whoop_block(strain, swim:)
      return if swim || strain.nil?

      "🔥 #{format('%.1f', strain)} Whoop Strain"
    end

    # The water-temperature line for an open-water swim, for example
    # "💧 Water temperature 15.5°C". A value with no fraction has no ".0" at the end: "59°F", not
    # "59.0°F". There is no space before the unit, as in the weather line.
    # @param median_temp_celsius [Numeric, nil] The median of the temperature stream of the
    #   activity.
    # @param unit [Symbol] :celsius or :fahrenheit, which the athlete selects.
    def water_temp_block(median_temp_celsius, unit:)
      return if median_temp_celsius.nil?

      formatted =
        if unit == :fahrenheit
          "#{format('%.1f', (median_temp_celsius * 9.0 / 5) + 32)}°F"
        else
          "#{format('%.1f', median_temp_celsius)}°C"
        end

      "💧 Water temperature #{formatted.sub(/\.0(?=°)/, '')}"
    end

    # The lines that Zwift writes in the description of its activity. The composer puts them at the
    # top of the stat lines, in the order of Zwift, with no blank line between them.
    # @return [String, nil] Each line that matches ZWIFT_LINE and is not a stat line, or nil when
    #   there is none.
    def zwift_lines(description)
      description.to_s.split("\n").map(&:strip).select { |line| zwift_line?(line) }.join("\n").presence
    end

    # @return [String, nil] The words of the 🗺️ line in a description, for example
    #   "Chili Pepper in Watopia", or nil with no such line.
    def zwift_location(description)
      description.to_s.split("\n").lazy.filter_map { |line| line.strip[ZWIFT_MAP_LINE, :location] }.first
    end

    # ⚠️ A stat line also starts with an emoji. Without the stat_line? check, each run of the
    # generator would copy the stat lines again.
    def zwift_line?(line) = line.match?(ZWIFT_LINE) && !stat_line?(line)

    # @return [Boolean] True when a line starts with one of STAT_EMOJIS.
    def stat_line?(line)
      plain = line.delete(VARIATION_SELECTOR)
      STAT_EMOJIS.any? { |emoji| plain.start_with?(emoji) }
    end

    private_class_method :zwift_line?
  end
end
