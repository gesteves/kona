require "rails_helper"

RSpec.describe AdminNavPresenter do
  include ActiveSupport::Testing::TimeHelpers

  def nav(**options)
    described_class.new(quarantine_count: 0, apps_needing_attention: 0, place: nil, published_at: nil,
                        scheduled_at: nil, time_zone: "America/Denver", **options)
  end

  def copy(key, **options) = I18n.t("admin.site_status.#{key}", **options)

  describe "#attention?" do
    it "is true for spam or for an app, and false for neither" do
      expect(nav.attention?).to be(false)
      expect(nav(quarantine_count: 1).attention?).to be(true)
      expect(nav(apps_needing_attention: 1).attention?).to be(true)
    end
  end

  describe "#site_status" do
    before { travel_to(Time.utc(2026, 12, 31, 20)) }
    after { travel_back }

    it "is nil when it knows no time" do
      expect(nav.site_status).to be_nil
    end

    it "gives the time alone for today, in the timezone of the owner" do
      expect(nav(published_at: Time.utc(2026, 12, 31, 18, 6)).site_status)
        .to eq(copy("published_today", time: "11:06 AM"))
    end

    # 05:00 UTC is still the previous day in Denver.
    it "adds the date for an earlier day" do
      expect(nav(published_at: Time.utc(2026, 12, 31, 5)).site_status)
        .to eq(copy("published_on", date: "December 30", time: "10:00 PM"))
    end

    it "gives the next publish alone, or after the last one" do
      scheduled = copy("scheduled", time: "1:52 PM")
      at = Time.utc(2026, 12, 31, 20, 52)

      expect(nav(scheduled_at: at).site_status).to eq(scheduled)
      expect(nav(published_at: Time.utc(2026, 12, 31, 18, 6), scheduled_at: at).site_status)
        .to eq("#{copy("published_today", time: "11:06 AM")} #{scheduled}")
    end
  end
end
