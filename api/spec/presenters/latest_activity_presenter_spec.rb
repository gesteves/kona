require "rails_helper"

RSpec.describe LatestActivityPresenter do
  let(:today) { Date.new(2026, 12, 31) }
  let(:activity) do
    { id: "i1", type: "Ride", name: "Zwift - Boarstone", start_date_local: "2026-12-31T10:42:00", moving_time: 7450, distance: 62_120.0,
      total_elevation_gain: 368.8, stream_types: %w[time latlng] }
  end

  def present(changes = {})
    described_class.new(activity.merge(changes), path: "/activities/i1", map_path: "/map", course_map_path: "/activities/i1/course-map", unit: :imperial, today: today)
  end

  it "gives the words and the numbers of the newest activity" do
    expect(present).to have_attributes(title: "Boarstone", sport_name: I18n.t("admin.share_cards.sports.cycling"), stats: "2:04:10, 38.6 mi, 1,210 ft",
                                       started: I18n.t("admin.share_cards.latest.started", day: I18n.t("admin.days.today"), time: "10:42 AM"))
  end

  it "gives one line for a row, with the name of its day" do
    expect(present(start_date_local: "2026-12-30T10:42:00").summary).to eq("#{I18n.t("admin.days.yesterday")}, 2:04:10, 38.6 mi")
    expect(present(start_date_local: "2026-12-29T10:42:00").summary).to start_with("Tuesday, ")
    expect(present(start_date_local: "2026-12-20T10:42:00").summary).to start_with("December 20, ")
    expect(present(start_date_local: "2025-12-20T10:42:00").summary).to start_with("December 20, 2025, ")
  end

  it "leaves out a climb of zero, and a time that it cannot read" do
    expect(present(total_elevation_gain: 0).stats).to eq("2:04:10, 38.6 mi")
    expect(present(start_date_local: nil)).to have_attributes(started: nil, summary: "2:04:10, 38.6 mi")
  end

  it "has a map only with GPS data" do
    expect(present.map?).to be(true)
    expect(present(stream_types: %w[time]).map?).to be(false)
    expect(present(stream_types: nil).map?).to be(false)
  end
end
