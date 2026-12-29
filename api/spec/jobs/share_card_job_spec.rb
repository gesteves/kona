require "rails_helper"

RSpec.describe ShareCardJob do
  let(:store) { ShareCardStore.new }
  let(:builder) { instance_double(ShareCardData, build: share_card_data("planned" => "2x20 @ 90%")) }

  before do
    allow(ShareCardData).to receive(:new).and_return(builder)
    allow(ActivityDescription::Llm).to receive(:planned_summary).and_return("2×20-min at 90% FTP")
  end

  it "stores the data with the summary of Claude as its subtitle" do
    described_class.new.perform("i1")

    expect(store.data("i1")).to include("title" => "Boarstone +1", "subtitle" => "2×20-min at 90% FTP")
    expect(store.summary("i1")).to eq("2×20-min at 90% FTP")
  end

  it "uses the stored summary the next time" do
    store.save_summary("i1", "Mine")
    described_class.new.perform("i1")

    expect(store.data("i1")["subtitle"]).to eq("Mine")
    expect(ActivityDescription::Llm).not_to have_received(:planned_summary)
  end

  it "keeps the other subtitle when Claude gives no summary, or fails" do
    allow(ActivityDescription::Llm).to receive(:planned_summary).and_return(nil)
    described_class.new.perform("i1")
    expect(store.data("i1")["subtitle"]).to eq("Tempus Fugit in Watopia")

    allow(ActivityDescription::Llm).to receive(:planned_summary).and_raise("overloaded")
    described_class.new.perform("i1")
    expect(store.data("i1")["subtitle"]).to eq("Tempus Fugit in Watopia")
  end

  it "stores the cause of a failure, and does not raise" do
    { ShareCardData::Unsupported.new("no") => "unsupported", SocketError.new("no") => "unavailable" }.each do |error, cause|
      allow(builder).to receive(:build).and_raise(error)
      described_class.new.perform("i1")
      expect(store.activity("i1")).to eq("status" => "failed", "error" => cause)
    end
  end
end
