require "rails_helper"

RSpec.describe ShareCardStore do
  subject(:store) { described_class.new }

  it "lets one caller only claim an activity" do
    expect(store.claim("i1")).to be(true)
    expect(store.claim("i1")).to be(false)
    expect(store.activity("i1")).to eq("status" => "processing")
  end

  it "keeps the settings and the summary when it forgets the data" do
    store.ready("i1", { "title" => "Ride" })
    store.save_settings("i1", { "title" => "Mine" })
    store.save_summary("i1", "2 hours easy")
    store.forget("i1")

    expect(store.data("i1")).to be_nil
    expect(store.settings("i1")).to eq("title" => "Mine")
    expect(store.summary("i1")).to eq("2 hours easy")
  end

  it "starts a new card with the last style and format, and does not change a card with settings" do
    store.save_settings("i1", {})
    store.remember("style" => "dark", "title" => "Mine")
    store.remember("format" => "post")

    expect(store.settings("i2")).to eq("style" => "dark", "format" => "post")
    expect(store.settings("i1")).to eq({})
  end

  # ⚠️ `volatile-lru` and the backup both depend on this: a key with no TTL is a durable record.
  it "gives each key a TTL" do
    store.claim("i1")
    store.failed("i2", "unavailable")
    store.save_settings("i1", {})
    store.remember("style" => "dark")
    store.save_image("a", "png")
    store.fail_image("b")
    store.save_thumbnail("i1", "jpeg")
    store.fail_thumbnail("i2")
    store.basemap("mapbox", "path") { "map" }

    expect($redis.keys("#{described_class::PREFIX}*").map { |key| $redis.ttl(key) }).to all(be_positive)
  end

  it "gives a different image key for each input, and one key for each order of the settings" do
    key = store.image_key({ "a" => 1 }, { "x" => 1, "y" => 2 }, "story")

    expect(store.image_key({ "a" => 1 }, { "y" => 2, "x" => 1 }, "story")).to eq(key)
    expect(store.image_key({ "a" => 1 }, { "x" => 1, "y" => 2 }, "post")).not_to eq(key)
    expect(store.image_key({ "a" => 2 }, { "x" => 1, "y" => 2 }, "story")).not_to eq(key)
  end

  it "knows a card that the owner changed" do
    expect(store.saved?("i1")).to be(false)
    store.save_summary("i1", "2 hours easy")
    expect(store.saved?("i1")).to be(false)
    store.save_settings("i1", {})
    expect(store.saved?("i1")).to be(true)
  end

  it "makes a base map one time" do
    made = 0
    2.times { expect(store.basemap("mapbox", "path") { made += 1; "map" }).to eq("map") }

    expect(made).to eq(1)
  end
end
