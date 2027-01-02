require "rails_helper"

RSpec.describe CourseMapRenderJob do
  let(:store) { CourseMapStore.new }
  let(:renderer) { instance_double(CourseMapRenderer, preview: "jpeg", export: "png") }

  before do
    allow(CourseMapRenderer).to receive(:new).and_return(renderer)
    store.ready("i1", { "route" => [] })
    store.want_image("i1", "slot", "key")
  end

  def perform(part) = described_class.new.perform("i1", "square", {}, "key", "slot", part)

  it "keeps the preview, and keeps an export for a shorter time" do
    perform("preview")
    expect(store.image("key")).to eq("jpeg")
    expect($redis.ttl("course_maps:image:key")).to be > CourseMapStore::EXPORT_TTL.to_i

    $redis.del("course_maps:image:key")
    perform("export")
    expect(store.image("key")).to eq("png")
    expect($redis.ttl("course_maps:image:key")).to be <= CourseMapStore::EXPORT_TTL.to_i
  end

  it "makes no image that no page waits for" do
    store.want_image("i1", "slot", "later")
    perform("export")
    expect(CourseMapRenderer).not_to have_received(:new)
  end

  it "tells the request about a failure" do
    allow(renderer).to receive(:export).and_raise(ShareCardMap::Error)
    perform("export")
    expect(store.image("key")).to eq(:failed)
  end
end
