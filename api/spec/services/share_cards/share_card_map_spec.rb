require "rails_helper"

RSpec.describe ShareCardMap do
  let(:frame) { ShareCardMap::Frame.new(width: 1080, height: 300, top: 0, padding: 48, zoom: 0.0) }
  let(:style) { StaticMap::DEFAULT_STYLE_URL }

  def png(width, height) = Vips::Image.black(width, height, bands: 3).copy(interpretation: :srgb).pngsave_buffer

  describe MapboxCardMap do
    let(:route) { [ [ 46.2, -119.3, 0.0 ], [ 46.3, -119.2, 15_000.0 ] ] }

    before { stub_env("MAPBOX_ACCESS_TOKEN" => "pk.test") }

    it "puts the route in the frame, and gives Mapbox no track" do
      stub_streamed_get(body: png(1080, 300))
      result = ShareCardMap.build(route: route, frame: frame, world: nil, style: style)

      expect(result.points.flatten.each_slice(2)).to all(satisfy { |x, y| x.between?(47, 1033) && y.between?(47, 253) })
      expect(result.points.first[1]).to be > result.points.last[1]
      expect(HTTParty).to have_received(:get).with(%r{\Ahttps://api\.mapbox\.com/styles/v1/mapbox/[\w-]+/static/-119\.25\d*,46\.25\d*,[\d.]+,0/540x150@2x\?access_token=pk\.test\z}, anything)
    end

    it "keeps the map, thus an edit of the text makes no request" do
      stub_streamed_get(body: png(1080, 300))
      2.times { ShareCardMap.build(route: route, frame: frame, world: nil, style: style) }

      expect(HTTParty).to have_received(:get).once
    end

    it "gives a larger map with the bleed, at the same position" do
      stub_streamed_get(body: png(1080, 300))
      card, large = [ frame, frame.with(bleed_x: 540, bleed_y: 500) ].map do |size|
        ShareCardMap.build(route: route, frame: size, world: nil, style: style).points.first
      end

      expect(large.zip(card).map { |a, b| a - b }).to match([ be_within(0.1).of(540), be_within(0.1).of(500) ])
      expect(HTTParty).to have_received(:get).with(%r{,0/1080x650@2x}, anything)
    end

    it "moves the route by the pixels of the owner" do
      stub_streamed_get(body: png(1080, 300))
      card, moved = [ frame, frame.with(x: 100.0, y: -40.0) ].map { |size| ShareCardMap.build(route: route, frame: size, world: nil, style: style).points.first }

      expect(moved.zip(card).map { |a, b| a - b }).to match([ be_within(0.5).of(100), be_within(0.5).of(-40) ])
    end

    it "raises when Mapbox gives no map" do
      stub_streamed_get(body: "no", code: 500)
      expect { ShareCardMap.build(route: route, frame: frame, world: nil, style: style) }.to raise_error(ShareCardMap::Error)
    end
  end

  describe ZwiftCardMap do
    let(:world) { ZwiftWorld.new(name: "Test", image: "https://zwift.test/map.png", northwest: [ 1.0, 0.0 ], southeast: [ 0.0, 1.0 ]) }
    let(:route) { [ [ 0.4, 0.4, 0.0 ], [ 0.6, 0.6, 10_000.0 ] ] }
    let(:directory) { Pathname(Dir.mktmpdir) }

    before do
      stub_const("ZwiftCardMap::DIRECTORY", directory)
      stub_streamed_get("https://zwift.test/map.png", body: png(400, 400))
    end

    after { directory.rmtree }

    it "fills the frame when the world is not wide enough, and gives the credit" do
      result = ShareCardMap.build(route: route, frame: frame, world: world, style: style)

      expect([ result.image.width, result.image.height ]).to eq([ 1080, 300 ])
      expect(result.credit).to eq("© Zwift")
      expect(result.points.flatten.each_slice(2)).to all(satisfy { |x, y| x.between?(0, 1080) && y.between?(0, 300) })
    end

    it "gets each world map one time" do
      2.times { ShareCardMap.build(route: route, frame: frame, world: world, style: style) }

      expect(HTTParty).to have_received(:get).once
    end

    # ⚠️ A move can put the end of the world map in the card, and also most of it outside.
    it "gives an image of the right size at each position, and moves the route with the map" do
      still = ShareCardMap.build(route: route, frame: frame, world: world, style: style).points.first
      moved = ShareCardMap.build(route: route, frame: frame.with(x: 90.0), world: world, style: style).points.first
      expect(moved[0] - still[0]).to be_within(0.01).of(90)

      [ -2.0, 0.0, 2.0 ].product([ -3000.0, 0.0, 3000.0 ], [ -3000.0, 200.0 ], [ 0, 540 ]).each do |zoom, x, y, bleed|
        image = ShareCardMap.build(route: route, frame: frame.with(zoom: zoom, x: x, y: y, bleed_x: bleed, bleed_y: bleed), world: world, style: style).image
        expect(image.size).to eq([ 1080 + 2 * bleed, 300 + 2 * bleed ])
      end
    end

    it "shows more of the world when the owner zooms out" do
      near, far = [ 0.0, -0.5 ].map do |zoom|
        points = ShareCardMap.build(route: route, frame: frame.with(zoom: zoom), world: world, style: style).points
        points.last[0] - points.first[0]
      end

      expect(far).to be < near
    end
  end

  it "zooms in to two times the scale, also above the limit of a route that fits by itself" do
    near = frame.with(zoom: 1.0)
    base = near.fit([ [ 0, 0 ], [ 1, 1 ] ], max: 10)
    expect(near.place(*base, within: [ 1, 1 ]).first).to eq(20)
  end

  it "has the bounds of each world in the right order" do
    expect(ZwiftWorld.all).to all(satisfy { |world| world.northwest[0] > world.southeast[0] && world.northwest[1] < world.southeast[1] })
    expect(ZwiftWorld.at(-11.65, 166.95).name).to eq("Watopia")
    expect(ZwiftWorld.at(0, 0)).to be_nil
  end
end
