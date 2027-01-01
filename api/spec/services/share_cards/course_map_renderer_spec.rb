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

  it "makes the three images in their sizes, and keeps no base map in Redis" do
    expect(size(renderer("landscape").preview)).to eq([ 1920, 1440 ])
    expect(size(renderer("square").layer)).to eq([ 3240, 3120 ])
    expect(size(renderer("landscape").export)).to eq([ 2560, 1920 ])
    expect(size(renderer("square").export)).to eq([ 2560, 2560 ])
    expect(frames.map { |_, options| options[:cache] }).to all(be(false))
    expect(described_class.export_size("landscape")).to eq([ 2560, 1920 ])
  end

  # ⚠️ Mapbox puts other labels on a map of another size.
  it "asks for the same map for the preview, for the center of the layer, and for the export" do
    %i[preview layer export].each { |part| renderer("square").public_send(part) }
    preview, center, bleed, export = frames.map(&:first)
    expect([ preview, center ]).to all(eq(export))
    expect(bleed).to have_attributes(width: 1080, bleed_x: 540)
    expect(frames.map { |_, options| options[:labels] }).to eq([ true, true, false, true ])
  end

  it "draws the line and the dots at the same place in each image" do
    images = { preview: [ 0, 0, 1920 / 1080.0 ], layer: [ 540, 500, 1.5 ], export: [ 0, 0, 2560 / 1080.0 ] }.transform_values.with_index do |(left, top, factor), index|
      image = Vips::Image.new_from_buffer(renderer("square").public_send(%i[preview layer export][index]), "")
      ->(x, y) { image.getpoint(((x + left) * factor).round, ((y + top) * factor).round) }
    end
    # The center of a dot, its edge, and a point that is not on it.
    [ [ 300, 400 ], [ 303, 400 ], [ 330, 400 ] ].each do |x, y|
      expect(images.values.map { |at| at.call(x, y) }).to all(match(images[:export].call(x, y).map { |value| be_within(30).of(value) }))
    end
    expect(images[:export].call(330, 400)).to eq([ 0, 0, 0 ])
  end

  # ⚠️ A hidden part must not reach the map.
  it "gives no image when all of the route is hidden" do
    settings["hide_first"] = 20_000
    expect(renderer("square").export).to be_nil
    expect(ShareCardMap).not_to have_received(:build)
  end
end
