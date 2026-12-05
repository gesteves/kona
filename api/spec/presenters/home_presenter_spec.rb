require "rails_helper"

RSpec.describe HomePresenter do
  subject(:presenter) do
    described_class.new(quarantine_count: quarantine_count, apps: apps,
                        uploads_processing: uploads_processing, tracks_processing: tracks_processing)
  end

  let(:quarantine_count) { 0 }
  let(:uploads_processing) { 0 }
  let(:tracks_processing) { 0 }
  let(:broken) { [] }
  let(:connected_count) { 2 }
  let(:apps) { instance_double(ConnectedAppList, needing_attention: broken, connected_count: connected_count) }

  def card(path)
    presenter.cards.find { |c| c.path == path }
  end

  it "gives one card for each part, in the order of the nav" do
    expect(presenter.cards.map(&:path)).to eq(%w[/contentful/uploads /course-maps /spam /connected-apps])
  end

  context "when nothing needs the owner" do
    it "says so on each card, and no card asks for attention" do
      expect(card("/contentful/uploads").status).to eq(I18n.t("admin.home.show.uploads.idle"))
      expect(card("/course-maps").status).to eq(I18n.t("admin.home.show.tracks.idle"))
      expect(card("/spam").status).to eq(I18n.t("admin.home.show.spam.empty"))
      expect(card("/connected-apps").status).to eq(I18n.t("admin.home.show.apps.connected", count: 2))
      expect(presenter.cards.map(&:attention)).to all(be(false))
    end
  end

  context "when jobs are running" do
    let(:uploads_processing) { 3 }
    let(:tracks_processing) { 1 }

    it "counts them" do
      expect(card("/contentful/uploads").status).to eq(I18n.t("admin.home.show.uploads.processing", count: 3))
      expect(card("/course-maps").status).to eq(I18n.t("admin.home.show.tracks.processing", count: 1))
    end
  end

  context "when spam is waiting" do
    let(:quarantine_count) { 4 }

    it "counts it and asks for attention" do
      expect(card("/spam").status).to eq(I18n.t("admin.home.show.spam.waiting", count: 4))
      expect(card("/spam").attention).to be(true)
    end
  end

  context "when apps need attention" do
    let(:broken) { [ instance_double(ConnectedAppPresenter, name: "Whoop"), instance_double(ConnectedAppPresenter, name: "Strava") ] }

    it "names them and asks for attention" do
      expect(card("/connected-apps").status)
        .to eq(I18n.t("admin.home.show.apps.attention", count: 2, names: "Whoop and Strava"))
      expect(card("/connected-apps").attention).to be(true)
    end
  end

  context "when no app is connected" do
    let(:connected_count) { 0 }

    it "says so" do
      expect(card("/connected-apps").status).to eq(I18n.t("admin.home.show.apps.none"))
    end
  end
end
