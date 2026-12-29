require "rails_helper"

RSpec.describe Intervals do
  subject(:service) { described_class.new }

  before do
    allow($redis).to receive(:get).and_return(nil)
    allow($redis).to receive(:setex)
  end

  describe "#race_events" do
    it "asks for the A, B, and C races of the date" do
      allow(service).to receive(:get_json!).and_return([ { name: "Grand Teton Half Marathon", type: "Run" } ])

      expect(service.race_events(Date.new(2026, 10, 4))).to eq([ { name: "Grand Teton Half Marathon", type: "Run" } ])
      expect(service).to have_received(:get_json!).with(
        a_string_ending_with("/events"),
        hash_including(query: { oldest: "2026-10-04", newest: "2026-10-04", category: "RACE_A,RACE_B,RACE_C" })
      )
    end
  end

  describe "#scheduled_workouts" do
    it "asks for the workouts and the races of the date" do
      allow(service).to receive(:get_json!).and_return([ { id: 7, name: "Long Run", type: "Run", workout_doc: {} } ])

      expect(service.scheduled_workouts(Date.new(2026, 12, 27))).to eq([ { name: "Long Run", type: "Run" } ])
      expect(service).to have_received(:get_json!).with(
        a_string_ending_with("/events"),
        hash_including(
          query: { oldest: "2026-12-27", newest: "2026-12-27", category: "WORKOUT,RACE_A,RACE_B,RACE_C" },
          timeout: described_class::CALENDAR_TIMEOUT
        )
      )
    end

    it "gives an empty list for a date with no events" do
      allow(service).to receive(:get_json!).and_return([])

      expect(service.scheduled_workouts(Date.new(2026, 12, 28))).to eq([])
    end
  end

  describe "#planned_workout" do
    let(:event) do
      { id: 7, category: "WORKOUT", type: "Run", name: "Long Run", description: "65 minutes easy", moving_time: 3900 }
    end

    it "gives the workout in the shape of TrainerRoad#planned_workouts" do
      allow(service).to receive(:get_json!).and_return(event)

      expect(service.planned_workout(7)).to eq(
        name: "Long Run", sport: "Running", description: "65 minutes easy", duration_minutes: 65
      )
      expect(service).to have_received(:get_json!).with(a_string_ending_with("/events/7"), anything)
    end

    it "accepts a workout with no duration and no description" do
      allow(service).to receive(:get_json!).and_return(event.merge(moving_time: nil, description: ""))

      expect(service.planned_workout(7)).to include(duration_minutes: nil, description: nil)
    end

    it "gives nil for an event that is not a workout" do
      allow(service).to receive(:get_json!).and_return(event.merge(category: "RACE_A"))

      expect(service.planned_workout(7)).to be_nil
    end
  end

  describe "#temperature_unit" do
    it "honors the explicit fahrenheit flag" do
      allow(service).to receive(:get_json!).and_return({ fahrenheit: true, measurement_preference: "meters" })
      expect(service.temperature_unit).to eq(:fahrenheit)
    end

    it "derives fahrenheit from an imperial measurement preference" do
      allow(service).to receive(:get_json!).and_return({ measurement_preference: "feet" })
      expect(service.temperature_unit).to eq(:fahrenheit)
    end

    it "defaults metric athletes to celsius, and to celsius on error" do
      allow(service).to receive(:get_json!).and_return({ measurement_preference: "meters" })
      expect(service.temperature_unit).to eq(:celsius)

      allow(service).to receive(:get_json!).and_raise("boom")
      expect(service.temperature_unit).to eq(:celsius)
    end
  end

  describe "#activity_streams" do
    it "requests repeated bare types params (not HTTParty's array form)" do
      allow(service).to receive(:get_json!).and_return([])

      service.activity_streams("a1", types: %w[heat_strain_index time])

      expect(service).to have_received(:get_json!)
        .with(%r{/activity/a1/streams\?types=heat_strain_index&types=time\z}, anything)
    end

    it "returns nil when streams aren't available" do
      allow(service).to receive(:get_json!).and_raise("boom")
      expect(service.activity_streams("a1", types: %w[temp time])).to be_nil
    end
  end

  describe "#activity_gpx" do
    let(:url) { "https://intervals.icu/api/v1/activity/a1/gpx-file" }

    it "gives the GPX document, with basic auth" do
      stub_streamed_get(url, body: "<gpx/>")

      expect(service.activity_gpx("a1")).to eq("<gpx/>")
      expect(HTTParty).to have_received(:get).with(url, hash_including(basic_auth: hash_including(username: "API_KEY")))
    end

    it "gives nil when Intervals.icu refuses the activity" do
      stub_streamed_get(url, body: "", code: 422)

      expect(service.activity_gpx("a1")).to be_nil
    end

    # ⚠️ Each hop would get the API key.
    it "follows no redirect" do
      stub_streamed_get(url, body: "", code: 302, headers: { "location" => "https://elsewhere.test/a.gpx" })

      expect(service.activity_gpx("a1")).to be_nil
      expect(HTTParty).to have_received(:get).once
    end
  end

  describe "wellness and sport settings writes" do
    it "PUTs partial wellness updates with basic auth and raises HttpError on failure" do
      response = instance_double(HTTParty::Response, success?: false, code: 400, body: "bad request", request: nil)
      allow(HTTParty).to receive(:put).and_return(response)

      expect { service.update_wellness!("2026-07-09", weight: 74.5) }
        .to raise_error(ApplicationService::HttpError) { |e| expect(e.status).to eq(400) }

      expect(HTTParty).to have_received(:put).with(
        %r{/athlete/.*/wellness/2026-07-09\z},
        hash_including(body: { weight: 74.5 }.to_json, basic_auth: hash_including(username: "API_KEY"))
      )
    end

    it "PUTs partial sport settings by activity type, and keeps the HR zones" do
      response = instance_double(HTTParty::Response, success?: true, code: 200, body: "{}", request: nil)
      allow(HTTParty).to receive(:put).and_return(response)

      service.update_sport_settings!("Ride", ftp: 265, indoor_ftp: 265)

      expect(HTTParty).to have_received(:put).with(
        %r{/athlete/.*/sport-settings/Ride\?recalcHrZones=false\z},
        hash_including(body: { ftp: 265, indoor_ftp: 265 }.to_json, basic_auth: hash_including(username: "API_KEY"))
      )
    end
  end

  describe "#update_activity!" do
    it "PUTs only the given fields with basic auth" do
      response = instance_double(HTTParty::Response, success?: true, code: 200, body: "{}", request: nil)
      allow(HTTParty).to receive(:put).and_return(response)

      service.update_activity!("i1", Location: "Tempus Fugit in Watopia")

      expect(HTTParty).to have_received(:put).with(
        %r{/api/v1/activity/i1\z},
        hash_including(body: { Location: "Tempus Fugit in Watopia" }.to_json, basic_auth: hash_including(username: "API_KEY"))
      )
    end
  end

  describe "location sync reads and writes" do
    let(:ok) { instance_double(HTTParty::Response, success?: true, code: 200, body: "{}", request: nil) }

    it "reads the athlete profile fresh (uncached) with basic auth" do
      expect(service).to receive(:get_json!)
        .with(a_string_matching(%r{/athlete/}), hash_including(basic_auth: hash_including(username: "API_KEY")))
        .and_return({ city: "Denver", timezone: "America/Denver" })

      expect(service.athlete_profile).to include(city: "Denver", timezone: "America/Denver")
    end

    it "PUTs only the present profile fields as JSON" do
      allow(HTTParty).to receive(:put).and_return(ok)

      service.update_athlete_profile(city: "Denver", timezone: "America/Denver")

      expect(HTTParty).to have_received(:put).with(
        %r{/athlete/[^/]*\z},
        hash_including(body: { city: "Denver", timezone: "America/Denver" }.to_json, basic_auth: hash_including(username: "API_KEY"))
      )
    end

    it "returns the weather-config forecasts array (empty when none configured)" do
      allow(service).to receive(:get_json!).and_return({ forecasts: [ { id: 1 } ] })
      expect(service.weather_config).to eq([ { id: 1 } ])

      allow(service).to receive(:get_json!).and_return({})
      expect(service.weather_config).to eq([])
    end

    it "PUTs the weather config wrapped under :forecasts" do
      allow(HTTParty).to receive(:put).and_return(ok)
      forecasts = [ { id: 0, provider: "OPEN_WEATHER", enabled: true } ]

      service.update_weather_config(forecasts)

      expect(HTTParty).to have_received(:put).with(
        %r{/athlete/[^/]*/weather-config\z},
        hash_including(body: { forecasts: forecasts }.to_json)
      )
    end
  end

  describe "#search_activities!" do
    # ⚠️ The search of Intervals.icu is approximate.
    it "keeps only the activities whose name has each word" do
      names = [ "Escape from Alcatraz – Run", "Zwift - TrainerRoad: Lachat", "Sacré Trois! in Paris" ]
      allow(HTTParty).to receive(:get).and_return(http_response(names.map { |name| { name: name } }))

      expect(described_class.new.search_activities!("run ALCATRAZ").pluck(:name)).to eq(names.first(1))
      expect(described_class.new.search_activities!("sacre").pluck(:name)).to eq(names.last(1))
    end
  end
end
