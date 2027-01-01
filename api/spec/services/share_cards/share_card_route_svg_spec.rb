require "rails_helper"

RSpec.describe ShareCardRouteSvg do
  def draw(**options) = described_class.draw([ [ 10, 10 ], [ 90, 50 ] ], width: 100, height: 60, color: "#bf0222", line_width: 8, **options)

  it "has the checkered flag at the finish when the caller names no marker" do
    expect(draw).to eq(draw(finish: "flag"))
    expect(draw).to include('id="flag"')
  end

  it "has a red dot with a white X for a DNF" do
    svg = draw(finish: "dnf")
    expect(svg).to include(%(<circle cx="90" cy="50" r="16" fill="#{described_class::DOT_DNF}"/>), 'stroke="#fff" stroke-width="4"')
    expect(svg).not_to include('id="flag"')
  end
end
