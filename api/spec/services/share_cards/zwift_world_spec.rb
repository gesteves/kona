require "rails_helper"

RSpec.describe ZwiftWorld do
  # @return [Array<Float>] The position on the image of the northwest corner of the bounds.
  def northwest_of(name) = described_class.named(name).then { |world| world.project(*world.northwest) }

  it "puts north at the top of an image" do
    expect(northwest_of("Watopia")).to eq([ 0.0, 0.0 ])
  end

  # ⚠️ Without this, a track in these worlds is on the wrong part of the map, and not on its roads.
  it "puts north at the right of the images that Zwift turned" do
    expect(described_class.all.select(&:turned).map(&:name)).to eq([ "Makuri Islands", "France", "Paris", "Scotland" ])
    expect(northwest_of("Makuri Islands")).to eq([ 1.0, 0.0 ])
  end

  it "puts a run in Neokyo on the city" do
    x, y = described_class.at(-10.805142, 165.83943).project(-10.805142, 165.83943)

    expect([ x, y ]).to match([ be_within(0.001).of(0.411), be_within(0.001).of(0.632) ])
  end
end
