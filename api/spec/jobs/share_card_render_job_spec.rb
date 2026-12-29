require "rails_helper"

RSpec.describe ShareCardRenderJob do
  let(:store) { ShareCardStore.new }
  let(:renderer) { instance_double(ShareCardRenderer, render: "png", render_map: "jpeg") }

  before do
    store.ready("i1", share_card_data)
    store.want_image("i1", "post", "key")
    allow(ShareCardRenderer).to receive(:new).and_return(renderer)
  end

  def perform = described_class.new.perform("i1", "post", { "title" => "Mine" }, "key")

  it "stores the image of the settings" do
    perform

    expect(store.image("key")).to eq("png")
    expect(ShareCardRenderer).to have_received(:new).with(data: share_card_data, format: "post", settings: having_attributes(changes: { "title" => "Mine" }))
  end

  it "stores the map only, and marks a failure for a card with no map" do
    store.want_image("i1", "post-map", "map")
    described_class.new.perform("i1", "post", {}, "map", "post-map", "map")
    expect(store.image("map")).to eq("jpeg")

    allow(renderer).to receive(:render_map).and_return(nil)
    store.want_image("i1", "post-map", "none")
    described_class.new.perform("i1", "post", {}, "none", "post-map", "map")
    expect(store.image("none")).to eq(:failed)
  end

  it "does not render an image that is there" do
    2.times { perform }

    expect(renderer).to have_received(:render).once
  end

  it "does not render an image that a later edit replaced" do
    store.want_image("i1", "post", "later")
    perform

    expect(renderer).not_to have_received(:render)
  end

  it "marks a failure, and does not raise" do
    allow(renderer).to receive(:render).and_raise(ShareCardMap::Error, "no map")
    perform

    expect(store.image("key")).to eq(:failed)
  end

  it "marks a failure when the data is gone" do
    store.forget("i1")
    perform

    expect(store.image("key")).to eq(:failed)
  end
end
