require "rails_helper"

RSpec.describe ShareCardRoute do
  let(:route) { Array.new(11) { |n| [ 40.0 + n, 10.0, n * 100.0 ] } }

  it "cuts at the exact distance, between two points" do
    trimmed = described_class.trim(route, first: 150, last: 250)

    expect(trimmed.first).to eq([ 41.5, 10.0, 150.0 ])
    expect(trimmed.last).to eq([ 47.5, 10.0, 750.0 ])
  end

  # ⚠️ This is the privacy control: no point of a hidden part goes to the map.
  it "keeps no point of a hidden part" do
    trimmed = described_class.trim(route, first: 150, last: 250)

    expect(trimmed.map(&:last)).to all(be_between(150, 750))
  end

  it "gives the full route with nothing to hide, and nothing when all of it is hidden" do
    expect(described_class.trim(route)).to eq(route)
    expect(described_class.trim(route, first: 600, last: 600)).to eq([])
    expect(described_class.trim([], first: 1)).to eq([])
  end
end
