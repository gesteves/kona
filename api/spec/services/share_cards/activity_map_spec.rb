require "rails_helper"

RSpec.describe ActivityMap do
  let(:activity) { { id: "i1", type: "Ride" } }
  let(:streams) { [ { type: "time", data: [ 0, 1 ] }, { type: "latlng", data: [ 43.48, 43.49 ], data2: [ -110.76, -110.75 ] } ] }
  let(:intervals) { instance_double(Intervals, activity!: activity, activity_streams: streams) }
  let(:image) { Vips::Image.black(described_class::WIDTH, described_class::HEIGHT, bands: 3).copy(interpretation: :srgb) }
  let(:map) { instance_double(ShareCardMap::Result, image: image, points: [ [ 100.0, 100.0 ], [ 600.0, 400.0 ] ]) }

  before do
    allow(map).to receive(:with_labels) { |drawn| drawn }
    allow(ShareCardMap).to receive(:build).and_return(map)
  end

  def render = described_class.new(intervals: intervals).render("i1")

  it "draws the route on the map, and gives a JPEG" do
    drawn = Vips::Image.new_from_buffer(render, "")

    expect([ drawn.width, drawn.height ]).to eq([ described_class::WIDTH, described_class::HEIGHT ])
    red, green, = drawn.getpoint(350, 250)
    expect(red).to be > green + 80
  end

  it "gives nothing for an activity with no route" do
    allow(intervals).to receive(:activity_streams).and_return([])

    expect(render).to be_nil
    expect(ShareCardMap).not_to have_received(:build)
  end

  it "gives nothing for a Zwift world that has no map" do
    activity[:source] = "ZWIFT"

    expect(render).to be_nil
  end
end
