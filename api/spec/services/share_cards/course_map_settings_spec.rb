require "rails_helper"

RSpec.describe CourseMapSettings do
  it "starts with the defaults, and has no change" do
    settings = described_class.new
    expect(settings.to_h).to eq(described_class::DEFAULTS)
    expect(settings.changes).to eq({})
  end

  it "makes each value safe" do
    settings = described_class.new("shape" => "round", "finish" => "<b>", "hide_first" => "-4", "landscape_zoom" => "9", "square_x" => "NaN", "other" => "1")
    expect(settings.to_h).to eq(described_class::DEFAULTS.merge("landscape_zoom" => 2.0))
  end

  it "keeps the position of each shape apart" do
    settings = described_class.new("landscape_x" => 5, "square_x" => 7)
    expect(settings.view("square")).to eq(zoom: 0.0, x: 7.0, y: 0.0)
    expect(settings.for_shape("square")).to include("shape" => "square", "square_x" => 7.0)
    expect(settings.for_shape("square")).not_to include("landscape_x")
  end
end
