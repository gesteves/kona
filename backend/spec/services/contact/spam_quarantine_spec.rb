require "rails_helper"

RSpec.describe SpamQuarantine do
  # A plain Hash in place of the Redis hash. Thus the code that removes old entries, the code that
  # puts them in order, and the code that gives one entry one time all run, and they do not run
  # against a group of stubbed values.
  let(:store) { {} }

  before do
    allow($redis).to receive(:hset) { |_key, field, value| store[field] = value }
    allow($redis).to receive(:hget) { |_key, field| store[field] }
    allow($redis).to receive(:hgetall) { store.dup }
    allow($redis).to receive(:hlen) { store.size }
    allow($redis).to receive(:hdel) { |_key, *fields| fields.count { |f| !store.delete(f).nil? } }
  end

  # Writes an entry directly into the test store, and it does not call #store. Thus the test can set
  # the timestamp.
  def seed(id:, received_at:, name: "Spammer", context: {})
    store[id] = {
      "id" => id, "name" => name, "email" => "spam@example.com", "message" => "buy now",
      "context" => context, "received_at" => received_at.utc.iso8601
    }.to_json
  end

  describe ".reason_of" do
    it "gives the stored reason, and an Akismet mark for an entry with none" do
      expect(described_class.reason_of("reason" => "abusive")).to eq(described_class::ABUSIVE)
      expect(described_class.reason_of({})).to eq(described_class::AKISMET)
    end
  end

  describe "#next_expiry" do
    it "gives the time that the oldest message goes away" do
      expect(described_class.new.next_expiry).to be_nil

      oldest = Time.now.utc.floor - 5.days
      seed(id: "a", received_at: oldest + 1.day)
      seed(id: "b", received_at: oldest)
      expect(described_class.new.next_expiry).to eq(oldest + described_class::RETENTION)
    end
  end

  describe "#store" do
    it "writes the submission under a generated id and returns it" do
      id = described_class.new.store(name: "Ivan", email: "ivan@example.com",
        message: "cheap pills", context: { "ip" => "203.0.113.7" }, reason: described_class::ABUSIVE)

      expect(id).to be_present
      payload = JSON.parse(store.fetch(id))
      expect(payload).to include(
        "id" => id,
        "name" => "Ivan",
        "email" => "ivan@example.com",
        "message" => "cheap pills",
        "context" => { "ip" => "203.0.113.7" },
        "reason" => "abusive"
      )
      expect(payload["received_at"]).to be_present
    end

    it "keeps the arrival time of the request, and not the time of the store" do
      arrived = 2.hours.ago.utc.iso8601
      id = described_class.new.store(name: "Ivan", email: "ivan@example.com", message: "hi",
        context: { "received_at" => arrived }, reason: described_class::AKISMET)

      expect(JSON.parse(store.fetch(id))["received_at"]).to eq(arrived)
    end

    it "tolerates a nil context" do
      id = described_class.new.store(name: "Ivan", email: "ivan@example.com", message: "hi", context: nil, reason: described_class::AKISMET)

      expect(JSON.parse(store.fetch(id))["context"]).to eq({})
    end

    # The removal on the write path is what limits the growth when nobody opens the page.
    it "drops expired entries as it writes" do
      seed(id: "old", received_at: 31.days.ago)

      described_class.new.store(name: "Ivan", email: "ivan@example.com", message: "hi", reason: described_class::AKISMET)

      expect(store.keys).not_to include("old")
    end

    it "trims back to MAX_ENTRIES oldest-first" do
      stub_const("#{described_class}::MAX_ENTRIES", 2)
      seed(id: "oldest", received_at: 3.days.ago)
      seed(id: "middle", received_at: 2.days.ago)
      seed(id: "newest", received_at: 1.day.ago)

      described_class.new.store(name: "Ivan", email: "ivan@example.com", message: "hi", reason: described_class::AKISMET)

      expect(store.keys).not_to include("oldest", "middle")
      expect(store.keys).to include("newest")
    end
  end

  describe "#all" do
    it "returns the messages newest first" do
      seed(id: "older", received_at: 2.days.ago)
      seed(id: "newer", received_at: 1.hour.ago)

      expect(described_class.new.all.map { |m| m["id"] }).to eq(%w[newer older])
    end

    it "drops entries past the retention window, in Redis as well as in the result" do
      seed(id: "expired", received_at: 31.days.ago)
      seed(id: "fresh", received_at: 1.day.ago)

      expect(described_class.new.all.map { |m| m["id"] }).to eq([ "fresh" ])
      expect(store.keys).to eq([ "fresh" ])
    end

    # One incorrect field must not stop the full page.
    it "drops an unparseable entry rather than raising" do
      store["broken"] = "{not json"
      seed(id: "fine", received_at: 1.day.ago)

      expect(described_class.new.all.map { |m| m["id"] }).to eq([ "fine" ])
      expect(store.keys).to eq([ "fine" ])
    end

    it "drops an entry with an unusable timestamp" do
      store["undated"] = { "id" => "undated", "received_at" => "whenever" }.to_json

      expect(described_class.new.all).to be_empty
    end

    it "is empty when nothing is quarantined" do
      expect(described_class.new.all).to eq([])
    end
  end

  describe "#take" do
    it "returns the message and removes it" do
      seed(id: "abc", received_at: 1.day.ago, name: "Ivan")

      expect(described_class.new.take("abc")).to include("id" => "abc", "name" => "Ivan")
      expect(store).not_to have_key("abc")
    end

    # ⚠️ This is the purpose of the read and delete in one step: two clicks must not send the email
    # two times.
    it "returns nil on a second call for the same id" do
      seed(id: "abc", received_at: 1.day.ago)
      quarantine = described_class.new

      expect(quarantine.take("abc")).to be_present
      expect(quarantine.take("abc")).to be_nil
    end

    it "returns nil for an unknown id" do
      expect(described_class.new.take("nope")).to be_nil
    end
  end

  describe "#restore" do
    it "puts a taken message back with its id and its arrival time" do
      seed(id: "abc", received_at: 1.day.ago, name: "Ivan")
      quarantine = described_class.new
      payload = quarantine.take("abc")

      quarantine.restore(payload)

      expect(quarantine.take("abc")).to eq(payload)
    end
  end

  describe "#delete" do
    it "reports whether anything was removed" do
      seed(id: "abc", received_at: 1.day.ago)
      quarantine = described_class.new

      expect(quarantine.delete("abc")).to be true
      expect(quarantine.delete("abc")).to be false
    end
  end

  describe "#count" do
    it "counts what's in the hash" do
      seed(id: "a", received_at: 1.day.ago)
      seed(id: "b", received_at: 2.days.ago)

      expect(described_class.new.count).to eq(2)
    end
  end
end
