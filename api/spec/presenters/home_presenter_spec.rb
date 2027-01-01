require "rails_helper"

RSpec.describe HomePresenter do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.utc(2026, 12, 31, 18, 0) } # 11:00 AM in Denver.
  let(:broken) { [] }
  let(:values) { {} }

  around { |example| travel_to(now) { example.run } }

  def presenter
    described_class.new(**{ quarantine_count: 0, quarantine_expires_at: nil, apps: instance_double(ConnectedAppList, needing_attention: broken),
                            uploads: [], tracks: [], posts: [], republish_at: nil, published_at: nil, time_zone: "America/Denver" }.merge(values))
  end

  def words(key, **options) = I18n.t("admin.home.show.#{key}", **options)

  it "is empty when nothing happens" do
    expect(presenter).to have_attributes(alerts: [], publishing: [], scheduled: [], done_today: [])
  end

  describe "#alerts" do
    let(:broken) { [ instance_double(ConnectedAppPresenter, name: "Whoop", impact: "Paused.") ] }

    it "gives each app that does not work, and then the spam" do
      values.merge!(quarantine_count: 3, quarantine_expires_at: now + 5.5.days)

      expect(presenter.alerts.map(&:to_h)).to match([
        hash_including(title: words("alerts.app.title", name: "Whoop"), text: "Paused.", path: "/connected-apps"),
        hash_including(title: words("alerts.spam.title", count: 3), text: words("alerts.spam.oldest", count: 6), path: "/spam")
      ])
    end

    it "does not say \"the oldest\" for one message, and never counts below zero" do
      values.merge!(quarantine_count: 1, quarantine_expires_at: now - 1.minute)

      expect(presenter.alerts.last.text).to eq(words("alerts.spam.only_one", count: 0))
    end
  end

  describe "#publishing" do
    it "gives a row for each track, and one row for all the images" do
      values[:tracks] = [ { "id" => "t1", "title" => "Run course", "status" => "processing" }, { "id" => "t2", "status" => "ready" } ]
      values[:uploads] = [ { "id" => "u1", "status" => "processing" }, { "id" => "u2", "status" => "processing" } ]

      tracks, uploads = presenter.publishing
      expect(tracks).to have_attributes(status_path: "/course-maps/status", rows: [ described_class::Row.new(title: "Run course", text: words("publishing.track"), ids: [ "t1" ]) ])
      expect(uploads.status_path).to eq("/contentful/uploads/status")
      expect(uploads.rows.sole).to have_attributes(title: words("publishing.uploads.title", count: 2), ids: %w[u1 u2])
    end
  end

  describe "#scheduled" do
    def scheduled(**attributes)
      instance_double(ScheduledPost, id: "a", at: now + 1.day, story?: false, text: "Hello", photo_count: 0, networks: %w[Bluesky Threads], editable?: false, **attributes)
    end

    it "gives the republish and the posts in the order of their times" do
      values.merge!(republish_at: now + 23.minutes, posts: [ scheduled(editable?: true), scheduled(id: "b", at: now + 1.minute, story?: true, text: "", photo_count: 2, networks: %w[Instagram]) ])

      expect(presenter.scheduled.map(&:to_h)).to match([
        hash_including(kind: :story, id: "b", editable: false, title: words("scheduled.story", count: 2), detail: "Instagram"),
        hash_including(kind: :republish, id: nil, day: I18n.t("admin.days.today"), time: "11:23 AM", detail: words("scheduled.republish.detail", count: 23)),
        hash_including(kind: :post, id: "a", editable: true, day: I18n.t("admin.days.tomorrow"), title: "Hello", detail: "Bluesky and Threads")
      ])
    end

    it "names a post with photos and no words, and cuts a long one" do
      values[:posts] = [ scheduled(text: "", photo_count: 1), scheduled(text: "word " * 100) ]

      expect(presenter.scheduled.first.title).to eq(words("scheduled.photos", count: 1))
      expect(presenter.scheduled.last.title.length).to be <= described_class::TEXT_LENGTH
    end
  end

  describe "#done_today" do
    # ⚠️ The day is the day of the owner. 06:00 UTC is yesterday in Denver.
    it "counts what is done since midnight in the timezone of the owner" do
      values[:uploads] = [ "2026-12-31T17:00:00Z", "2026-12-31T17:30:00Z", "2026-12-31T06:00:00Z", nil ].map { |at| { "status" => "published", "published_at" => at } }
      values[:tracks] = [ { "status" => "ready", "published_at" => "2026-12-31T17:45:00Z" }, { "status" => "failed", "published_at" => "2026-12-31T17:45:00Z" } ]
      values[:published_at] = now - 2.hours

      expect(presenter.done_today.map { |done| [ done.time, done.title ] }).to eq([
        [ "9:00 AM", words("done.site") ], [ "10:30 AM", words("done.uploads", count: 2) ], [ "10:45 AM", words("done.tracks", count: 1) ]
      ])
    end
  end
end
