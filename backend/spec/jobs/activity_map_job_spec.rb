require "rails_helper"

RSpec.describe ActivityMapJob do
  let(:store) { ShareCardStore.new }
  let(:map) { instance_double(ActivityMap, render: "jpeg") }

  before { allow(ActivityMap).to receive(:new).and_return(map) }

  def perform = described_class.new.perform("i1")

  it "stores the map one time" do
    2.times { perform }

    expect(store.thumbnail("i1")).to eq("jpeg")
    expect(map).to have_received(:render).once
  end

  it "marks a failure for an activity with no map, and does not raise" do
    allow(map).to receive(:render).and_return(nil)
    perform
    expect(store.thumbnail("i1")).to eq(:failed)

    $redis.flushdb
    allow(map).to receive(:render).and_raise(ShareCardMap::Error, "no map")
    perform
    expect(store.thumbnail("i1")).to eq(:failed)
  end
end
