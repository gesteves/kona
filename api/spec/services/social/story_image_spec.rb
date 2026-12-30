require "rails_helper"
require "vips"

RSpec.describe StoryImage do
  # A photo with a red left half and a blue right half.
  def photo(width, height)
    left = Vips::Image.black(width / 2, height, bands: 3) + [ 220, 0, 0 ]
    right = Vips::Image.black(width - width / 2, height, bands: 3) + [ 0, 0, 220 ]
    left.join(right, :horizontal).cast(:uchar).copy(interpretation: :srgb).jpegsave_buffer(Q: 95)
  end

  def render(bytes, **framing) = Vips::Image.new_from_buffer(described_class.render(bytes, **framing), "")

  it "makes a 9:16 JPEG for each shape and size of photo" do
    [ [ 4000, 3000 ], [ 3000, 4000 ], [ 200, 150 ], [ 4000, 300 ], [ 300, 4000 ], [ 1080, 1920 ] ].each do |width, height|
      [ { zoom: 1 }, { zoom: 2.37, x: 0.2, y: -0.3 }, { zoom: 99, x: 9, y: 9 } ].each do |framing|
        image = render(photo(width, height), **framing)
        expect([ image.width, image.height, image.get("vips-loader") ]).to eq([ 1080, 1920, "jpegload_buffer" ])
      end
    end
  end

  # The line between the two halves is clear in the photo, and blurred around it.
  it "shows the full photo above a blurred copy with the default framing" do
    image = render(photo(1000, 1000))

    expect(image.getpoint(530, 960)[0]).to be > 180
    expect(image.getpoint(550, 960)[0]).to be < 40
    expect(image.getpoint(550, 100)[0]).to be_between(60, 200)
  end

  it "makes the background with no blur" do
    stub_const("StoryImage::BLUR", 0)

    expect(render(photo(1000, 1000)).getpoint(520, 100)[0]).to be > 180
  end

  it "fills the image and moves the photo" do
    fill = 1920.0 / 1080
    expect(render(photo(1000, 1000), zoom: fill).getpoint(500, 5)[0]).to be > 180

    moved = render(photo(1000, 1000), zoom: fill, x: 0.3)
    expect(moved.getpoint(800, 5)[0]).to be > 180
    expect(moved.getpoint(900, 5)[0]).to be < 40
  end

  it "uses the default for a value that is not a number" do
    frame = described_class::Frame.new(width: 100, height: 100, zoom: "x", x: Float::NAN, y: nil)

    expect([ frame.zoom, frame.x, frame.y ]).to eq([ 1.0, 0.0, 0.0 ])
  end
end
