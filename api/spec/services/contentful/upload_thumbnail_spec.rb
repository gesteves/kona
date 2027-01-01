require "rails_helper"

RSpec.describe UploadThumbnail do
  subject(:thumbnails) { described_class.new }

  let(:id) { "a" * 32 }

  it "keeps a small square of the picture" do
    require "vips"
    picture = Vips::Image.black(300, 200, bands: 3).copy(interpretation: :srgb).jpegsave_buffer

    expect(thumbnails.store(id, picture)).to be(true)

    small = Vips::Image.new_from_buffer(thumbnails.fetch(id), "")
    expect([ small.width, small.height ]).to eq([ described_class::EDGE, described_class::EDGE ])
  end

  it "keeps nothing for bytes that it cannot read" do
    expect(thumbnails.store(id, "no picture")).to be(false)
    expect(thumbnails.fetch(id)).to be_nil
  end

  it "reads no key for an id with the wrong shape" do
    expect($redis).not_to receive(:get)

    expect(thumbnails.fetch("../x")).to be_nil
  end
end
