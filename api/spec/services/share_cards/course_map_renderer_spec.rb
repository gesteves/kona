require "rails_helper"

RSpec.describe CourseMapRenderer do
  let(:data) { { "unit" => "metric", "world" => nil, "route" => [ [ 43.60, -116.20, 0.0 ], [ 43.62, -116.25, 4500.0 ], [ 43.65, -116.15, 13_000.0 ] ] } }
  let(:settings) { {} }
  let(:frames) { [] }

  before do
    allow(ShareCardMap).to receive(:build) do |route:, frame:, **options|
      frames << [ frame, options ]
      image = Vips::Image.black(frame.image_width, frame.image_height).copy(interpretation: :srgb).bandjoin([ 0, 0 ])
      ShareCardMap::Result.new(image: image, points: route.map { |_| [ 300 * frame.scale, 400 * frame.scale ] }, credit: nil, labels: nil)
    end
  end

  def renderer(shape) = described_class.new(data: data, settings: CourseMapSettings.new(settings), shape: shape)

  def size(bytes) = Vips::Image.new_from_buffer(bytes, "").then { |image| [ image.width, image.height ] }

  it "makes the three images in their sizes, and keeps the base map of the export out of Redis" do
    expect(size(renderer("landscape").preview)).to eq([ 1080, 810 ])
    expect(size(renderer("square").layer)).to eq([ 2160, 2080 ])
    expect(size(renderer("landscape").export)).to eq([ 2560, 1920 ])
    expect(size(renderer("square").export)).to eq([ 2560, 2560 ])
    expect(frames.map { |_, options| options[:cache] }).to eq([ true, true, false, false ])
    expect(described_class.export_size("landscape")).to eq([ 2560, 1920 ])
  end

  it "draws the line and the dots at the same share of the map in each size" do
    small = Vips::Image.new_from_buffer(renderer("square").preview, "")
    large = Vips::Image.new_from_buffer(renderer("square").export, "")
    [ [ 300, 400 ], [ 318, 400 ], [ 300, 430 ] ].each do |x, y|
      factor = 2560 / 1080.0
      expect(large.getpoint((x * factor).round, (y * factor).round)).to match(small.getpoint(x, y).map { |value| be_within(25).of(value) })
    end
  end

  # ⚠️ A hidden part must not reach the map.
  it "gives no image when all of the route is hidden" do
    settings["hide_first"] = 20_000
    expect(renderer("square").export).to be_nil
    expect(ShareCardMap).not_to have_received(:build)
  end
end
