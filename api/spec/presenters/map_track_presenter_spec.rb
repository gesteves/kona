require "rails_helper"

RSpec.describe MapTrackPresenter do
  def present(overrides = {})
    described_class.new(
      record: {
        "id" => "morning_run_abc",
        "title" => "2026 Morning Run",
        "activity_type" => "Running",
        "status" => "ready",
        "uploaded_at" => "2026-07-25T13:32:14Z",
        "settings" => { "padding_top" => 80 }
      }.merge(overrides),
      show_path: "/course-maps/morning_run_abc",
      preview_path: "/course-maps/morning_run_abc/preview",
      download_path: "/course-maps/morning_run_abc/download",
      delete_path: "/course-maps/morning_run_abc",
      reset_path: "/course-maps/morning_run_abc/reset",
      today: Date.new(2026, 7, 26)
    )
  end

  describe "status" do
    it "answers each state, one at a time" do
      expect(present).to be_ready
      expect(present("status" => "processing")).to be_processing
      expect(present("status" => "failed")).to be_failed
    end

    # A record from an older version, and a record with an incorrect shape, must still render a
    # card.
    it "treats an unrecognized status as still processing" do
      expect(present("status" => "banana")).to have_attributes(status: "processing")
    end
  end

  describe "#icon" do
    it "follows the sport, and is a route for a sport that it does not know" do
      icons = [ "Running", "Road Biking", "Open Water Swimming", "Skiing" ].map { |type| present("activity_type" => type).icon }

      expect(icons).to eq(%w[person-running person-biking person-swimming route])
    end
  end

  describe "#details" do
    before { stub_env("TIME_ZONE" => "America/Denver") }

    def words(key, **values) = I18n.t("admin.course_maps.details.#{key}", **values)

    it "gives the day, and the distance when the record has one" do
      expect(present.details).to eq(words("on_date", date: "July 25"))
      expect(present("distance" => 21_097, "distance_unit" => "imperial").details)
        .to eq(words("on_date_distance", distance: "13.1 mi", date: "July 25"))
      expect(present("distance" => 21_097, "distance_unit" => "metric", "uploaded_at" => "2026-07-26T18:00:00Z").details)
        .to eq(words("today_distance", distance: "21.1 km"))
    end

    it "gives the day of a failure, and no day for an old record" do
      expect(present("status" => "failed", "failed_at" => "2026-07-24T18:00:00Z").details).to eq(words("failed_on", date: "July 24"))
      expect(present("status" => "failed").details).to eq(words("failed"))
    end

    it "is blank with no date that it can read" do
      expect(present("uploaded_at" => nil).details).to eq("")
    end
  end

  describe "#slider_max" do
    it "is the maximum of the design, or a larger value that the record holds" do
      expect(present.slider_max("padding")).to eq(160)
      expect(present.slider_max("margin")).to eq(10)
      expect(present("settings" => { "padding_left" => 300 }).slider_max("padding")).to eq(300)
      expect(present("settings" => { "margin_top" => 12.5 }).slider_max("margin")).to eq(13)
    end
  end

  describe "#settings" do
    it "keeps what's stored" do
      expect(present.setting("padding_top")).to eq(80)
    end

    # ⚠️ A record from before a setting existed must still render, thus each key gets a value.
    it "fills in a setting the stored record predates" do
      expect(present.setting("track_color")).to eq("#bf0222")
      expect(present.setting("style_preset")).to eq("mapbox://styles/mapbox/outdoors-v12")
    end
  end

  describe "the map style" do
    # A record from before the dropdown existed kept each style in style_url. That would now show a
    # Mapbox default in the "custom style" box.
    it "moves a Mapbox default out of the custom box and into the dropdown" do
      track = present("settings" => { "style_url" => "mapbox://styles/mapbox/dark-v11" })

      expect(track.setting("style_preset")).to eq("mapbox://styles/mapbox/dark-v11")
      expect(track.setting("style_url")).to eq("")
    end

    it "leaves a genuinely custom style where it is" do
      track = present("settings" => { "style_url" => "mapbox://styles/gesteves/winter" })

      expect(track.setting("style_url")).to eq("mapbox://styles/gesteves/winter")
    end
  end

  it "names a delete dialog uniquely per track" do
    expect(present.dialog_id).to eq("map-delete-morning_run_abc")
  end
end
