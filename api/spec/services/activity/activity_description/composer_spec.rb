require "rails_helper"

RSpec.describe ActivityDescription::Composer do
  describe ".headline" do
    it "preserves multi-paragraph user prose verbatim" do
      description = "Felt great today.\n\nNegative split the second half."
      expect(described_class.headline(description)).to eq(description)
    end

    it "strips our stat lines and any LLM-picked weather emoji line" do
      description = <<~TEXT.strip
        Big day out.

        🗓️ 2 hours of sweet spot
        🌤️ Mild and sunny with a light breeze
        ⚡️ Avg 200 W · NP 210 W
        🌡️ 72% heat adapted
        🔥 12.4 Whoop Strain
      TEXT
      expect(described_class.headline(description)).to eq("Big day out.")
    end

    # ⚠️ Only the emoji of a stat line mark it. A line that the owner wrote with another emoji stays.
    it "keeps a line of the owner that starts with another emoji" do
      description = "🏅 New PR!\n\n☀️ Clear, 64°F–71°F\n🔥 12.4 Whoop Strain"
      expect(described_class.headline(description)).to eq("🏅 New PR!")
    end

    it "strips a stat line with or without the variation selector" do
      expect(described_class.headline("Felt good.\n\n\u26A1 Avg 200 W\n\u26A1\uFE0F NP 210 W")).to eq("Felt good.")
    end

    it "strips the weather line of each condition, by day and by night" do
      expect(described_class.headline("Night run.\n\n🌙 Clear, 50°F\n🌨️ Flurries, 30°F")).to eq("Night run.")
    end

    it "collapses runs of blank lines left by stripped blocks" do
      description = "Line one.\n\n\n\n🔥 12.4 Whoop Strain\n\n\nLine two."
      expect(described_class.headline(description)).to eq("Line one.\n\nLine two.")
    end

    it "returns nil when only stat lines remain" do
      expect(described_class.headline("⚡️ Avg 200 W\n🔥 12.4 Whoop Strain")).to be_nil
    end

    it "returns nil for a blank description" do
      expect(described_class.headline(nil)).to be_nil
      expect(described_class.headline("  \n ")).to be_nil
    end
  end

  describe ".clean_name" do
    it "fixes the case and drops the trailing date" do
      expect(described_class.clean_name("ROUVY - Klahane Ridge - 2026-08-12")).to eq("Rouvy - Klahane Ridge")
    end

    it "fixes the case when there is no trailing date" do
      expect(described_class.clean_name("ROUVY - Klahane Ridge")).to eq("Rouvy - Klahane Ridge")
    end

    it "leaves a name without the uppercase prefix alone, date and all" do
      expect(described_class.clean_name("Rouvy - Klahane Ridge - 2026-08-12")).to eq("Rouvy - Klahane Ridge - 2026-08-12")
      expect(described_class.clean_name("Big Day - 2026-08-12")).to eq("Big Day - 2026-08-12")
    end

    it "removes the Intervals.icu prefix and keeps the Zwift one" do
      expect(described_class.clean_name("Zwift - Intervals icu: Long Run – 1:05")).to eq("Zwift - Long Run – 1:05")
      expect(described_class.clean_name("Zwift - Intervals.icu: Threshold Ride")).to eq("Zwift - Threshold Ride")
      expect(described_class.clean_name("Intervals icu: Threshold Run")).to eq("Threshold Run")
    end

    it "leaves Intervals.icu alone in the middle of a name" do
      expect(described_class.clean_name("Testing Intervals icu: Day 1")).to eq("Testing Intervals icu: Day 1")
      expect(described_class.clean_name("Zwift - Run Intervals")).to eq("Zwift - Run Intervals")
    end

    it "returns nil for a blank name" do
      expect(described_class.clean_name(nil)).to be_nil
      expect(described_class.clean_name(" ")).to be_nil
    end
  end

  describe ".power_block" do
    it "renders all fields, preferring the icu_-prefixed values" do
      activity = { type: "Ride", icu_average_watts: 200.4, icu_weighted_avg_watts: 210.6, icu_intensity: 71.4, icu_training_load: 98 }
      expect(described_class.power_block(activity)).to eq("⚡️ Avg 200 W · NP 211 W · IF 0.71 · TSS 98")
    end

    it "renders only the present fields" do
      expect(described_class.power_block({ type: "Ride", average_watts: 180 })).to eq("⚡️ Avg 180 W")
      expect(described_class.power_block({ type: "Ride", icu_training_load: 55 })).to eq("⚡️ TSS 55")
    end

    it "returns nil without power fields or for non-cycling activities" do
      expect(described_class.power_block({ type: "Ride" })).to be_nil
      expect(described_class.power_block({ type: "Run", icu_average_watts: 300 })).to be_nil
    end
  end

  describe ".heat_block" do
    it "rounds the adaptation score to a whole percentage" do
      expect(described_class.heat_block(heat_adaptation_score: 72.4)).to eq("🌡️ 72% heat adapted")
    end

    it "suppresses a zero, sub-1% or nil adaptation score" do
      expect(described_class.heat_block(heat_adaptation_score: 0)).to be_nil
      expect(described_class.heat_block(heat_adaptation_score: 0.4)).to be_nil
      expect(described_class.heat_block(heat_adaptation_score: nil)).to be_nil
    end
  end

  describe ".whoop_block" do
    it "formats the strain to one decimal" do
      expect(described_class.whoop_block(12.42, swim: false)).to eq("🔥 12.4 Whoop Strain")
      expect(described_class.whoop_block(8, swim: false)).to eq("🔥 8.0 Whoop Strain")
    end

    it "is suppressed for swims and nil strain" do
      expect(described_class.whoop_block(12.4, swim: true)).to be_nil
      expect(described_class.whoop_block(nil, swim: false)).to be_nil
    end
  end

  describe ".water_temp_block" do
    it "formats celsius with one decimal" do
      expect(described_class.water_temp_block(15.53, unit: :celsius)).to eq("💧 Water temperature 15.5°C")
    end

    it "converts to fahrenheit when preferred" do
      expect(described_class.water_temp_block(15.0, unit: :fahrenheit)).to eq("💧 Water temperature 59°F")
    end

    it "strips a trailing .0 so whole degrees read naturally" do
      expect(described_class.water_temp_block(16.0, unit: :celsius)).to eq("💧 Water temperature 16°C")
    end

    it "returns nil without a temperature" do
      expect(described_class.water_temp_block(nil, unit: :celsius)).to be_nil
    end
  end

  describe ".compose" do
    it "stacks the stat lines in canonical order" do
      composed = described_class.compose(
        planned: "2 hours of sweet spot",
        weather: "🌤️ Mild and sunny",
        water_temp: "💧 Water temperature 16°C",
        power: "⚡️ Avg 200 W",
        heat: "🌡️ 72% heat adapted",
        whoop: "🔥 12.4 Whoop Strain"
      )

      expect(composed).to eq(<<~TEXT.strip)
        🗓️ 2 hours of sweet spot
        🌤️ Mild and sunny
        💧 Water temperature 16°C
        ⚡️ Avg 200 W
        🌡️ 72% heat adapted
        🔥 12.4 Whoop Strain
      TEXT
    end

    it "separates the headline from the stat block with a blank line" do
      expect(described_class.compose(headline: "Felt great.", whoop: "🔥 12.4 Whoop Strain"))
        .to eq("Felt great.\n\n🔥 12.4 Whoop Strain")
    end

    it "returns just the headline when there are no stat lines" do
      expect(described_class.compose(headline: "Felt great.")).to eq("Felt great.")
    end

    it "returns an empty string when there's nothing at all" do
      expect(described_class.compose).to eq("")
    end
  end
  describe "the lines of Zwift" do
    let(:description) { "Felt good today\n\n🗺️ Waisted 8 in Watopia\n🎉 Leveled up today\n⚡️ Avg 200 W" }

    it "finds the lines, with or without the variation selector, in the order of Zwift" do
      expect(described_class.zwift_lines(description)).to eq("🗺️ Waisted 8 in Watopia\n🎉 Leveled up today")
      expect(described_class.zwift_lines("🗺 Volcano Circuit")).to eq("🗺 Volcano Circuit")
      expect(described_class.zwift_lines("🎉 Leveled up today")).to eq("🎉 Leveled up today")
      expect(described_class.zwift_lines("Felt good")).to be_nil
    end

    it "finds a line with an emoji that the code does not know, but never a stat line" do
      description = "🗺️ Volcano Circuit\n🏆 New critical power PR\n⚡️ Avg 200 W\n🔥 12.4 Whoop Strain"

      expect(described_class.zwift_lines(description)).to eq("🗺️ Volcano Circuit\n🏆 New critical power PR")
    end

    it "removes the lines from the headline only when asked" do
      expect(described_class.headline(description, zwift: true)).to eq("Felt good today")
      expect(described_class.headline(description)).to eq("Felt good today\n\n🗺️ Waisted 8 in Watopia\n🎉 Leveled up today")
    end

    it "puts the lines at the top of the stat lines, with no blank line" do
      expect(described_class.compose(headline: "Felt good today", zwift: "🗺️ Waisted 8 in Watopia\n🎉 Leveled up today", power: "⚡️ Avg 200 W"))
        .to eq("Felt good today\n\n🗺️ Waisted 8 in Watopia\n🎉 Leveled up today\n⚡️ Avg 200 W")
    end
  end

  describe ".zwift_location" do
    it "gets the route and the world from the map line, at any place in the description" do
      expect(described_class.zwift_location("Felt good\r\n\r\n🗺️ Waisted 8 in Watopia\r\n🔥 9.7 Whoop Strain"))
        .to eq("Waisted 8 in Watopia")
      expect(described_class.zwift_location("🗺 Sacré Trois! in Paris")).to eq("Sacré Trois! in Paris")
    end

    it "is nil with no complete map line" do
      [ nil, "", "Rode in Watopia", "🗺️ Volcano Circuit", "🎉 Leveled up in Watopia" ].each do |description|
        expect(described_class.zwift_location(description)).to be_nil, description.inspect
      end
    end
  end
end
