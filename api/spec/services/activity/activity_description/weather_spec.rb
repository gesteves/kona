require "rails_helper"

RSpec.describe ActivityDescription::Weather do
  let(:start) { Time.utc(2026, 9, 20, 12) }
  let(:activity) { { start_date: start.iso8601 } }
  let(:weather_kit) { double("WeatherKit", moon_phase: nil) }
  let(:air_quality) { double("GoogleAirQuality", history: nil) }

  # A track with one point each minute. Each step moves the given degrees of latitude and longitude.
  def streams_for(steps)
    latitude = 46.0
    longitude = -119.0
    times = []
    latitudes = []
    longitudes = []
    steps.each_with_index do |(dlat, dlon), minute|
      times << minute * 60
      latitudes << latitude
      longitudes << longitude
      latitude += dlat
      longitude += dlon
    end
    [ { type: "time", data: times }, { type: "latlng", data: latitudes, data2: longitudes } ]
  end

  def north(minutes) = Array.new(minutes) { [ 0.001, 0.0 ] }

  def south(minutes) = Array.new(minutes) { [ -0.001, 0.0 ] }

  def east(minutes) = Array.new(minutes) { [ 0.0, 0.001 ] }

  def west(minutes) = Array.new(minutes) { [ 0.0, -0.001 ] }

  def stop(minutes) = Array.new(minutes) { [ 0.0, 0.0 ] }

  def hour(offset, **fields)
    {
      forecastStart: (start + offset.hours).iso8601, temperature: 10.0, temperatureApparent: 10.0,
      windSpeed: 10.0, windGust: 15.0, windDirection: 0, cloudCover: 0.0, humidity: 0.5,
      conditionCode: "Clear", daylight: true
    }.merge(fields)
  end

  def weather(streams, unit: :celsius, headwind: true)
    described_class.new(activity, streams, unit: unit, headwind: headwind, weather_kit: weather_kit, air_quality: air_quality)
  end

  def summary(streams, **options) = weather(streams, **options).summary

  before do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset) })
  end

  it "gives nil with no GPS track" do
    expect(summary([ { type: "time", data: [ 0, 60 ] } ])).to be_nil
    expect(weather_kit).not_to have_received(:hourly)
  end

  it "asks for the hours from the start hour to two hours after the last sample" do
    summary(streams_for(north(61)))

    expect(weather_kit).to have_received(:hourly).with(46.0, -119.0, from: start, to: start + 3.hours)
  end

  # Each sample counts for one minute, thus each condition gets its true share of the time.
  it "gives each condition its true share of the time" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, conditionCode: "Clear"), hour(1, conditionCode: "Cloudy") ])

    # 12:00 to 12:50: clear to 12:30, then cloudy.
    result = summary(streams_for(north(51)))

    expect(result[:condition]).to eq("Clear")
  end

  it "interpolates between the hour before and the hour after each sample" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, temperature: 10.0), hour(1, temperature: 20.0) ])

    # One point, 30 minutes after the start hour.
    result = described_class.new(
      { start_date: (start + 30.minutes).iso8601 }, streams_for([ [ 0, 0 ] ]), unit: :celsius, weather_kit: weather_kit, air_quality: air_quality
    ).summary

    expect(result[:temperature]).to eq(min: 15.0, max: 15.0)
  end

  it "interpolates the wind direction across north, and not through south" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, windDirection: 350), hour(1, windDirection: 10) ])

    result = described_class.new(
      { start_date: (start + 30.minutes).iso8601 }, streams_for([ [ 0, 0 ] ]), unit: :celsius, weather_kit: weather_kit, air_quality: air_quality
    ).summary

    expect(result[:wind][:direction]).to eq("N")
  end

  # The wind comes from the north.
  it "gives the headwind share of a course into the wind" do
    expect(summary(streams_for(north(30)))[:headwind_percent]).to eq(100)
  end

  it "omits a headwind below HEADWIND_MIN_PERCENT" do
    expect(summary(streams_for(south(30)))).not_to have_key(:headwind_percent)
    # A square loop: one side of four is into the wind.
    expect(summary(streams_for(north(15) + east(15) + south(15) + west(15)))).not_to have_key(:headwind_percent)
  end

  it "gives half of an out-and-back into the wind" do
    expect(summary(streams_for(north(30) + south(30)))[:headwind_percent]).to be_within(2).of(50)
  end

  # A stop at a café is not wind from any direction.
  it "counts the moving time only" do
    expect(summary(streams_for(north(20) + stop(40) + south(20)))[:headwind_percent]).to be_within(2).of(50)
  end

  it "gives the highest gust, only when it is more than the top of the wind range" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, windGust: 20.0), hour(1, windGust: 30.0), hour(2, windGust: 30.0) ])
    expect(summary(streams_for(north(61)))[:wind][:gust]).to eq(30)

    allow(weather_kit).to receive(:hourly).and_return((0..2).map { |offset| hour(offset, windGust: 10.0) })
    expect(summary(streams_for(north(61)))[:wind]).not_to have_key(:gust)
  end

  it "gives no wind at all when it rounds to zero" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, windSpeed: 0.4, windGust: 3.0) })

    expect(summary(streams_for(north(61)))).not_to have_key(:wind)
  end

  it "omits the headwind when the mean wind is below HEADWIND_MIN_KPH" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, windSpeed: 5.0) })

    expect(summary(streams_for(north(30) + south(30)))).not_to have_key(:headwind_percent)
  end

  it "measures no headwind unless the caller asks for it" do
    expect(summary(streams_for(north(30)), headwind: false)).not_to have_key(:headwind_percent)
    expect(described_class.new(activity, streams_for(north(30)), unit: :celsius, weather_kit: weather_kit, air_quality: air_quality).summary)
      .not_to have_key(:headwind_percent)
    expect(weather(streams_for(north(30)), headwind: false).headwind_share).to be_nil
  end

  # The head component is the wind speed × the cosine of the angle to the direction of travel.
  it "counts a wind from an angle when its head component is HEADWIND_MIN_KPH or more" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, windSpeed: 20.0, windDirection: 60) })
    expect(summary(streams_for(north(30)))[:headwind_percent]).to eq(100)

    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, windSpeed: 10.0, windDirection: 60) })
    expect(summary(streams_for(north(30)))).not_to have_key(:headwind_percent)
  end

  # The mean wind is 12 km/h, but the first 15 minutes have less than 8 km/h.
  it "uses the wind of each leg, and not the mean wind of the ride" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, windSpeed: 4.0), hour(1, windSpeed: 20.0), hour(2, windSpeed: 20.0) ])

    expect(summary(streams_for(north(61)))[:headwind_percent]).to be_within(3).of(75)
  end

  # WeatherKit has hours at the start longitude only, thus the east legs have no weather.
  it "omits the legs past the WeatherKit coverage" do
    hours = (0..3).map { |offset| hour(offset) }
    allow(weather_kit).to receive(:hourly) { |_latitude, longitude, **| hours if longitude == -119.0 }

    expect(summary(streams_for(north(30) + east(15)))[:headwind_percent]).to eq(100)
  end

  it "measures the headwind of a bike ride and a run only" do
    %w[Ride GravelRide Run TrailRun].each { |type| expect(described_class.headwind?(type: type)).to be(true) }
    %w[OpenWaterSwim Hike AlpineSki Rowing].each { |type| expect(described_class.headwind?(type: type)).to be(false) }
    expect(described_class.headwind?(type: nil)).to be(false)
  end

  it "gives the share of the moving time also below HEADWIND_MIN_PERCENT" do
    result = weather(streams_for(north(15) + east(15) + south(15) + west(15)))

    expect(result.summary).not_to have_key(:headwind_percent)
    expect(result.headwind_share).to be_within(2).of(25)
  end

  it "converts to °F and mph for an athlete who uses Fahrenheit" do
    result = summary(streams_for(north(61)), unit: :fahrenheit)

    expect(result[:units]).to eq(temperature: "°F", wind: "mph")
    expect(result[:temperature]).to eq(min: 50.0, max: 50.0)
    expect(result[:wind][:speed]).to eq(min: 6, max: 6)
  end

  describe "the precipitation" do
    # 150 minutes: about 90 minutes of the first condition, then about 60 of the second.
    def spell(first, second)
      allow(weather_kit).to receive(:hourly).and_return(
        [ hour(0, conditionCode: first), hour(1, conditionCode: first), hour(2, conditionCode: second), hour(3, conditionCode: second) ]
      )
      summary(streams_for(north(150)))
    end

    it "gives the time of precipitation during part of the activity" do
      result = spell("Cloudy", "Rain")

      expect(result[:condition]).to eq("Cloudy")
      expect(result[:precipitation]).to eq(condition: "rain")
    end

    it "counts a storm code as precipitation" do
      expect(spell("Cloudy", "ScatteredThunderstorms")[:precipitation]).to include(condition: "scattered thunderstorms")
    end

    it "gives a precipitation of another type than the main condition" do
      expect(spell("Rain", "Snow")[:precipitation]).to include(condition: "snow")
    end

    # ⚠️ Not "Rain with 60 minutes of heavy rain": the two are one type.
    it "says nothing about a precipitation of the same type" do
      result = spell("Rain", "HeavyRain")

      expect(result[:condition]).to eq("Rain")
      expect(result).not_to have_key(:precipitation)
    end

    it "says nothing about the dry part of a wet activity" do
      expect(spell("Rain", "Cloudy")).not_to have_key(:precipitation)
    end

    # ⚠️ Haze is adverse weather, and it is not precipitation.
    it "does not count haze, wind, or smoke as precipitation" do
      expect(spell("Clear", "Haze")).not_to have_key(:precipitation)
    end
  end

  describe "the air quality" do
    it "gives the highest AQI of the start, the middle, and the end" do
      allow(air_quality).to receive(:history) { |_lat, _lon, time| { 0 => 30, 30 => 80, 60 => 50 }[((time - start) / 60).round] }

      expect(summary(streams_for(north(61)))[:aqi]).to eq(80)
      expect(air_quality).to have_received(:history).with(46.0, -119.0, start)
      expect(air_quality).to have_received(:history).exactly(3).times
    end

    it "gives a low AQI too" do
      allow(air_quality).to receive(:history).and_return(12)

      expect(summary(streams_for(north(61)))[:aqi]).to eq(12)
    end

    it "loses only the point that fails" do
      allow(ErrorReporter).to receive(:report_upstream)
      calls = 0
      allow(air_quality).to receive(:history) { (calls += 1) == 2 ? raise("timeout") : 40 }

      expect(summary(streams_for(north(61)))[:aqi]).to eq(40)
    end

    it "uses the points that give a reading" do
      allow(air_quality).to receive(:history) { |_lat, _lon, time| time == start ? 35 : nil }

      expect(summary(streams_for(north(61)))[:aqi]).to eq(35)
    end

    it "gives no AQI with no reading" do
      expect(summary(streams_for(north(61)))).not_to have_key(:aqi)
    end
  end

  it "omits feels like when it rounds to the same range as the temperature" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, temperatureApparent: 10.3) })

    expect(summary(streams_for(north(61)))).not_to have_key(:feels_like)
  end

  it "always gives the mean humidity" do
    expect(summary(streams_for(north(61)))[:humidity_percent]).to eq(50)

    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, humidity: nil) })
    expect(summary(streams_for(north(61)))).not_to have_key(:humidity_percent)
  end

  # ⚠️ The stamp convention of WeatherKit history is not certain, thus the error is the same on each side.
  it "takes the condition of the nearest hour" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, conditionCode: "Cloudy"), hour(1, conditionCode: "Rain") ])

    # 12:35 to 12:55, nearer to the wet hour.
    result = described_class.new(
      { start_date: (start + 35.minutes).iso8601 }, streams_for(north(21)), unit: :celsius, weather_kit: weather_kit, air_quality: air_quality
    ).summary

    expect(result[:condition]).to eq("Rain")
  end

  describe "the rate of precipitation" do
    # 30 minutes in one hour, thus each sample has the same rate.
    def code_with(code: "Cloudy", **fields)
      allow(weather_kit).to receive(:hourly).and_return((0..2).map { |offset| hour(offset, conditionCode: code, **fields) })
      summary(streams_for(north(30)))[:condition]
    end

    it "gives a wet code to a dry hour with a measurable rate" do
      expect(code_with(precipitationType: "rain", precipitationIntensity: 0.3)).to eq("Drizzle")
      expect(code_with(precipitationType: "rain", precipitationIntensity: 2.0)).to eq("Rain")
      expect(code_with(precipitationType: "rain", precipitationIntensity: 6.0)).to eq("Heavy rain")
      expect(code_with(precipitationType: "snow", precipitationIntensity: 0.3)).to eq("Flurries")
      expect(code_with(precipitationType: "snow", precipitationIntensity: 2.0)).to eq("Snow")
      expect(code_with(precipitationType: "sleet", precipitationIntensity: 1.0)).to eq("Sleet")
      expect(code_with(precipitationType: "hail", precipitationIntensity: 1.0)).to eq("Hail")
      expect(code_with(precipitationType: "mixed", precipitationIntensity: 1.0)).to eq("Mixed rainfall")
    end

    it "keeps the dry code below MIN_PRECIPITATION_MM_PER_HOUR, or with a clear type" do
      expect(code_with(precipitationType: "rain", precipitationIntensity: 0.04)).to eq("Cloudy")
      expect(code_with(precipitationType: "clear", precipitationIntensity: 1.0)).to eq("Cloudy")
    end

    it "never changes a code that is already precipitation" do
      expect(code_with(code: "Snow", precipitationType: "rain", precipitationIntensity: 2.0)).to eq("Snow")
    end

    it "interpolates the rate between the hours" do
      allow(weather_kit).to receive(:hourly).and_return(
        [ hour(0, conditionCode: "Cloudy", precipitationType: "rain", precipitationIntensity: 0.0),
          hour(1, conditionCode: "Cloudy", precipitationType: "rain", precipitationIntensity: 0.3),
          hour(2, conditionCode: "Cloudy", precipitationType: "rain", precipitationIntensity: 0.3) ]
      )

      # Dry at the start, then drizzle for the rest of the 100 minutes.
      result = summary(streams_for(north(100)))
      expect(result[:condition]).to eq("Drizzle")
      expect(result[:precipitation]).to be_nil
    end
  end

  describe "the sky-cover families" do
    def main_of(codes)
      allow(weather_kit).to receive(:hourly).and_return(codes.each_with_index.map { |code, offset| hour(offset, conditionCode: code) })
      summary(streams_for(north((codes.size - 1) * 60)))[:condition]
    end

    # Clear 90 minutes, mostly clear 120, partly cloudy 150: the clear family has 210.
    it "names the family with the most time, by its code with the most time" do
      expect(main_of(%w[Clear Clear MostlyClear MostlyClear PartlyCloudy PartlyCloudy PartlyCloudy])).to eq("Mostly clear")
    end

    # Cloudy 150 minutes, partly cloudy 120, mostly cloudy 90.
    it "keeps a code outside the families as a family of its own" do
      expect(main_of(%w[Cloudy Cloudy Cloudy PartlyCloudy PartlyCloudy MostlyCloudy MostlyCloudy])).to eq("Partly cloudy")
    end
  end

  describe "the condition facts" do
    # One code for each hour. Over 240 minutes, the first hour and the last hour each have about
    # 30 minutes, and each other hour has 60.
    def facts_of(codes, minutes: 240, **fields)
      allow(weather_kit).to receive(:hourly).and_return(codes.each_with_index.map { |code, offset| hour(offset, conditionCode: code, **fields) })
      summary(streams_for(north(minutes)))
    end

    it "gives a sky word alone as the condition, and no facts" do
      result = facts_of(%w[MostlyClear MostlyClear MostlyClear Clear Clear])

      expect(result[:condition]).to eq("Mostly clear")
      expect(result).not_to have_key(:conditions)
    end

    it "gives the precipitation with its share of the time, then the sky" do
      expect(facts_of(%w[Cloudy Cloudy Rain Cloudy Cloudy])[:conditions]).to eq([ "Precipitation: rain, part of the time", "Sky: cloudy" ])
    end

    it "gives each step of SHARE_WORDS" do
      expect(facts_of(%w[Cloudy Cloudy Cloudy Cloudy Rain])[:conditions].first).to eq("Precipitation: rain, briefly")
      expect(facts_of(%w[Cloudy Rain Rain Rain Rain])[:conditions].first).to eq("Precipitation: rain, most of the time")
      expect(facts_of(%w[Rain Rain Rain Rain Rain])[:conditions].first).to eq("Precipitation: rain, the whole time")
    end

    it "says on and off when a dry run separates two runs of precipitation" do
      expect(facts_of(%w[Cloudy Rain Cloudy Rain Cloudy])[:conditions].first).to eq("Precipitation: rain, part of the time, on and off")
    end

    # ⚠️ It rained the whole time: a thunderstorm does not stop the rain.
    it "gives a storm as a fact of its own, and it does not stop the rain" do
      expect(facts_of(%w[Rain Rain Rain Thunderstorms Rain])[:conditions])
        .to eq([ "Precipitation: rain, most of the time", "Precipitation: thunderstorms, part of the time" ])
    end

    it "omits the sky when the precipitation is most of the time" do
      expect(facts_of(%w[Cloudy Rain Rain Rain Rain])[:conditions]).to eq([ "Precipitation: rain, most of the time" ])
    end

    it "gives the wind word of the mean wind speed, and no wind below the last step" do
      expect([ 11.9, 12.0, 20.0, 29.0 ].map { |speed| facts_of(%w[Cloudy Cloudy Cloudy Cloudy Cloudy], windSpeed: speed)[:conditions] })
        .to eq([ nil, [ "Wind: breezy", "Sky: cloudy" ], [ "Wind: windy", "Sky: cloudy" ], [ "Wind: very windy", "Sky: cloudy" ] ])
    end

    # The Windy code comes from Apple, and the line prints the wind speed.
    it "gives no wind for a Windy code with a low wind speed, and the sky from the cloud cover" do
      result = facts_of(%w[Windy Windy Windy Windy Windy], cloudCover: 0.5)

      expect(result[:condition]).to eq("Partly cloudy")
      expect(result).not_to have_key(:conditions)
    end

    it "gives no wind for a code that already says the wind" do
      expect(facts_of(%w[Blizzard Blizzard Blizzard Blizzard Blizzard], windSpeed: 50.0)[:conditions])
        .to eq([ "Precipitation: blizzard, the whole time" ])
    end

    it "gives an air fact with its share of the time" do
      expect(facts_of(%w[Fog Fog Clear Clear Clear])[:conditions]).to eq([ "Air: fog, part of the time", "Sky: clear" ])
    end

    it "keeps MAX_FACTS, and drops the air and the sky first" do
      expect(facts_of(%w[Rain Rain Fog Snow Cloudy], windSpeed: 30.0)[:conditions])
        .to eq([ "Precipitation: rain, part of the time", "Precipitation: snow, part of the time", "Wind: very windy" ])
    end

    it "writes and in place of an ampersand" do
      expect(facts_of(%w[Cloudy Cloudy MixedRainAndSnow Cloudy Cloudy])[:conditions].first)
        .to eq("Precipitation: mixed rain and snow, part of the time")
    end

    # A code that the file does not have can be precipitation, and the facts would omit it.
    it "gives no facts with a code that config/conditions.yml does not have" do
      expect(facts_of(%w[Unknown Unknown Rain Rain Rain])).not_to have_key(:conditions)
    end
  end

  it "names the condition with the most time, with the phrase of config/conditions.yml" do
    allow(weather_kit).to receive(:hourly).and_return(
      [ hour(0, conditionCode: "MostlyCloudy"), hour(1, conditionCode: "MostlyCloudy"), hour(2, conditionCode: "Rain"), hour(3) ]
    )

    expect(summary(streams_for(north(100)))[:condition]).to eq("Mostly cloudy")
  end

  # A swim track can have a long GPS gap, thus each run is short and the conditions join them.
  it "names the main condition from the joined runs, and not from the raw samples" do
    allow(weather_kit).to receive(:hourly).and_return([ hour(0, conditionCode: "MostlyClear"), hour(1), hour(2) ])
    streams = [ { type: "time", data: [ 0, 1649, 1659 ] }, { type: "latlng", data: [ 46.0, 46.0, 46.0 ], data2: [ -119.0, -119.0, -119.0 ] } ]

    result = described_class.new({ start_date: (start + 26.minutes).iso8601 }, streams, unit: :celsius, weather_kit: weather_kit, air_quality: air_quality).summary

    expect(result[:condition]).to eq("Mostly clear")
  end

  it "gives the day emoji of the main condition in daylight, and the night emoji after dark" do
    expect(weather(streams_for(north(61))).emoji).to eq("☀️")

    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, daylight: false) })
    expect(weather(streams_for(north(61))).emoji).to eq("🌙")
  end

  describe "the moon" do
    before { allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, daylight: false) }) }

    it "gives the moon phase of the night in place of the crescent moon" do
      allow(weather_kit).to receive(:moon_phase).and_return("waxingGibbous")

      expect(weather(streams_for(north(61))).emoji).to eq("🌔")
      expect(weather_kit).to have_received(:moon_phase).with(a_value_within(0.01).of(46.03), -119.0, start + 30.minutes)
    end

    it "keeps the crescent moon with no phase, or when the call fails" do
      expect(weather(streams_for(north(61))).emoji).to eq("🌙")

      allow(ErrorReporter).to receive(:report_upstream)
      allow(weather_kit).to receive(:moon_phase).and_raise("timeout")
      expect(weather(streams_for(north(61))).emoji).to eq("🌙")
    end

    it "asks for no phase in daylight or under clouds" do
      allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, daylight: false, conditionCode: "Cloudy") })

      expect(weather(streams_for(north(61))).emoji).to eq("☁️")
      expect(weather_kit).not_to have_received(:moon_phase)
    end
  end

  describe "a hot or a cold activity" do
    def emoji_with(**fields)
      allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, **fields) })
      weather(streams_for(north(61))).emoji
    end

    it "gives the hot face above 95°F of feels-like, and not from the temperature" do
      expect(emoji_with(temperature: 33.0, temperatureApparent: 35.1)).to eq("🥵")
      expect(emoji_with(temperature: 36.0, temperatureApparent: 35.0)).to eq("☀️")
    end

    it "gives the cold face below 32°F of feels-like, and not from the temperature" do
      expect(emoji_with(temperature: 3.0, temperatureApparent: -0.1)).to eq("🥶")
      expect(emoji_with(temperature: -1.0, temperatureApparent: 0.0)).to eq("☀️")
    end

    it "keeps the emoji of adverse weather" do
      expect(emoji_with(temperatureApparent: 36.0, conditionCode: "Windy")).to eq("🌬️")
      expect(emoji_with(temperatureApparent: -15.0, conditionCode: "Snow")).to eq("🌨️")
    end

    it "keeps the emoji of an activity with precipitation for part of it" do
      allow(weather_kit).to receive(:hourly).and_return(
        [ hour(0, temperatureApparent: 36.0), hour(1, temperatureApparent: 36.0),
          hour(2, temperatureApparent: 36.0, conditionCode: "Rain"), hour(3, temperatureApparent: 36.0, conditionCode: "Rain") ]
      )

      expect(weather(streams_for(north(150))).emoji).to eq("☀️")
    end

    it "is a stat emoji, as each moon phase is" do
      [ described_class::HOT_EMOJI, described_class::COLD_EMOJI, *described_class::MOON_EMOJI.values ].each do |emoji|
        expect(ActivityDescription::Composer.stat_line?("#{emoji} Clear")).to be(true)
      end
    end
  end

  it "gives the one emoji of a condition with no day and night variants" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, conditionCode: "Rain") })

    expect(weather(streams_for(north(61))).emoji).to eq("🌧️")
  end

  # ⚠️ The line must start with a stat emoji, or the next run keeps it and adds a second one.
  it "gives FALLBACK_EMOJI for a condition that config/conditions.yml does not have" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, conditionCode: "Unknown") })

    result = weather(streams_for(north(61)))
    expect(result.emoji).to eq(described_class::FALLBACK_EMOJI)
    expect(result.summary[:condition]).to eq("Unknown")
    expect(ActivityDescription::Composer.stat_line?("#{result.emoji} Unknown")).to be(true)
  end

  it "gives FALLBACK_EMOJI and no condition when WeatherKit gives no condition" do
    allow(weather_kit).to receive(:hourly).and_return((0..3).map { |offset| hour(offset, conditionCode: nil) })

    result = weather(streams_for(north(61)))
    expect(result.emoji).to eq(described_class::FALLBACK_EMOJI)
    expect(result.summary).not_to have_key(:condition)
  end

  it "gives nil when WeatherKit has no data, after one call" do
    allow(weather_kit).to receive(:hourly).and_return(nil)

    expect(summary(streams_for(north(30)))).to be_nil
    expect(weather_kit).to have_received(:hourly).once
  end
  # WeatherKit has no data, for example for an activity older than its history.
  describe "the Intervals.icu fallback" do
    # 1 PM in Richland, Washington.
    let(:day) { Time.utc(2026, 9, 20, 20) }
    let(:intervals_weather) do
      {
        has_weather: true, min_weather_temp: 17.2, max_weather_temp: 21.2, min_feels_like: 13.6, max_feels_like: 18.0,
        average_wind_speed: 3.0, average_wind_gust: 5.0, prevailing_wind_deg: 22, headwind_percent: 62.4,
        average_clouds: 0, max_rain: 0.0, max_snow: 0.0
      }
    end

    before { allow(weather_kit).to receive(:hourly).and_return(nil) }

    def fallback(at: day, streams: streams_for(north(30)), headwind: false, **fields)
      described_class.new(
        { start_date: at.iso8601 }.merge(intervals_weather).merge(fields), streams,
        unit: :fahrenheit, headwind: headwind, weather_kit: weather_kit, air_quality: air_quality
      )
    end

    it "uses the raw weather of the activity, with no humidity and no time of precipitation" do
      allow(air_quality).to receive(:history).and_return(39)

      expect(fallback.summary).to eq(
        units: { temperature: "°F", wind: "mph" }, condition: "Clear",
        temperature: { min: 63, max: 70 }, feels_like: { min: 56, max: 64 },
        wind: { direction: "NNE", speed: { min: 7, max: 7 }, gust: 11 }, aqi: 39
      )
      expect(fallback.emoji).to eq("☀️")
    end

    it "derives the condition from the rain, the snow, and the cloud cover" do
      expect(fallback(max_rain: 0.4).summary[:condition]).to eq("Rain")
      expect(fallback(max_snow: 0.2).summary[:condition]).to eq("Snow")
      expect(fallback(max_rain: 0.4, max_snow: 0.2).summary[:condition]).to eq("Mixed rain & snow")
      expect([ 5, 20, 50, 70, 95 ].map { |clouds| fallback(average_clouds: clouds).summary[:condition] })
        .to eq([ "Clear", "Mostly clear", "Partly cloudy", "Mostly cloudy", "Cloudy" ])
    end

    it "gives the night emoji after sunset" do
      # 1 AM in Richland, Washington.
      expect(fallback(at: Time.utc(2026, 9, 20, 8)).emoji).to eq("🌙")
    end

    describe "with the weather summary of Intervals.icu" do
      let(:intervals) { double("Intervals", activity_weather_summary: weather_summary) }
      let(:weather_summary) { { min_wind_speed: 1.0, max_wind_speed: 4.0, max_wind_gust: 7.0, max_showers: 0.0 } }

      def fallback_with_summary(**fields)
        described_class.new(
          { id: "i1", start_date: day.iso8601 }.merge(intervals_weather).merge(fields), streams_for(north(30)),
          unit: :fahrenheit, weather_kit: weather_kit, air_quality: air_quality, intervals: intervals
        )
      end

      it "gives the wind range and the highest gust" do
        expect(fallback_with_summary.summary[:wind]).to eq(direction: "NNE", speed: { min: 2, max: 9 }, gust: 16)
        expect(intervals).to have_received(:activity_weather_summary).with("i1")
      end

      # ⚠️ Intervals.icu keeps the showers apart from the rain.
      it "names rain for showers alone" do
        weather_summary[:max_showers] = 0.3

        expect(fallback_with_summary.summary[:condition]).to eq("Rain")
      end

      it "uses the fields of the activity when the summary fails" do
        allow(intervals).to receive(:activity_weather_summary).and_return(nil)

        expect(fallback_with_summary.summary[:wind]).to eq(direction: "NNE", speed: { min: 7, max: 7 }, gust: 11)
      end
    end

    it "gives the headwind of a bike ride from HEADWIND_MIN_PERCENT" do
      expect(fallback(headwind: true).summary[:headwind_percent]).to eq(62)
      expect(fallback(headwind_percent: 37.4, headwind: true).summary).not_to have_key(:headwind_percent)
      expect(fallback.summary).not_to have_key(:headwind_percent)
    end

    it "gives the headwind share of Intervals.icu only when the caller asks for it" do
      expect(fallback(headwind: true).headwind_share).to eq(62)
      expect(fallback(headwind_percent: 37.4, headwind: true).headwind_share).to eq(37)
      expect(fallback.headwind_share).to be_nil
    end

    it "gives no wind when the average rounds to zero" do
      expect(fallback(average_wind_speed: 0.1).summary).not_to have_key(:wind)
    end

    # ⚠️ No GPS track means no WeatherKit, thus no weather from Intervals.icu either.
    it "gives nil with no GPS track" do
      expect(fallback(streams: []).summary).to be_nil
    end

    it "gives nil when Intervals.icu has no weather either" do
      expect(fallback(has_weather: false).summary).to be_nil
    end
  end
end
