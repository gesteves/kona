require "rails_helper"

RSpec.describe CourseMapJob do
  let(:store) { CourseMapStore.new }

  def build_with(...) = allow_any_instance_of(CourseMapData).to receive(:build).and_raise(...)

  it "keeps the data" do
    allow_any_instance_of(CourseMapData).to receive(:build).with("i1").and_return({ "id" => "i1" })
    described_class.new.perform("i1")
    expect(store.data("i1")).to eq("id" => "i1")
  end

  it "keeps the cause of a failure" do
    { "unsupported" => ShareCardData::Unsupported, "not_found" => ApplicationService::HttpError.new(404, "", "Intervals.icu"), "unavailable" => CourseMapData::NoStreams }.each do |cause, error|
      build_with(error)
      described_class.new.perform("i1")
      expect(store.activity("i1")["error"]).to eq(cause)
    end
  end
end
