require "rails_helper"

RSpec.describe SocialSettings do
  def settings(**raw) = described_class.new(ActionController::Parameters.new(raw))

  # The payload of each network for the first post of a thread, and for a later one.
  def payloads(settings, network) = [ true, false ].map { |first| settings.payload(network, first: first) }

  it "starts from the defaults, with no settings at all" do
    [ nil, "", "x", {} ].each do |raw|
      expect(described_class.new(raw)).to have_attributes(to_h: described_class::DEFAULTS, valid?: true)
    end
  end

  it "adds nothing to the job of Bluesky or Threads for the defaults, and says both settings of Mastodon" do
    expect(payloads(settings, "bluesky")).to eq([ {}, {} ])
    expect(payloads(settings, "threads")).to eq([ {}, {} ])
    expect(payloads(settings, "mastodon")).to all(eq("visibility" => "public", "quote_policy" => "public"))
  end

  it "opens again from what a ScheduledDraft holds" do
    saved = settings(bluesky: { reply: "some", who: [ "", "mentioned" ], quotes: "0" }, threads: { review: "1" })

    expect(described_class.new(JSON.parse(saved.to_h.to_json, symbolize_names: true)).to_h).to eq(saved.to_h)
  end

  describe "Bluesky" do
    it "limits the replies at the first post only, and the quotes at each post" do
      some = settings(bluesky: { reply: "some", who: %w[followers mentioned], quotes: "0" })
      expect(payloads(some, "bluesky")).to eq([ { "replies" => %w[followers mentioned], "quotes" => false }, { "quotes" => false } ])
    end

    it "sends an empty list for nobody, whatever is ticked" do
      nobody = settings(bluesky: { reply: "nobody", who: %w[followers], quotes: "1" })
      expect(payloads(nobody, "bluesky")).to eq([ { "replies" => [] }, {} ])
    end

    # ⚠️ The browser sends no `who` at all when no box is ticked. The default must not come back.
    it "knows that some people with no choice is nobody that the owner named" do
      expect(settings(bluesky: { reply: "some", quotes: "1" })).to be_no_repliers
      expect(settings(bluesky: { reply: "some", who: %w[following] })).not_to be_no_repliers
      expect(settings(bluesky: { reply: "anyone" })).not_to be_no_repliers
    end
  end

  describe "Mastodon" do
    it "sends both settings with each post" do
      expect(payloads(settings(mastodon: { visibility: "unlisted", quotes: "followers" }), "mastodon"))
        .to all(eq("visibility" => "unlisted", "quote_policy" => "followers"))
    end

    it "lets nobody quote a private post, whatever the form says" do
      expect(payloads(settings(mastodon: { visibility: "private", quotes: "public" }), "mastodon"))
        .to all(eq("visibility" => "private", "quote_policy" => "nobody"))
    end
  end

  # ⚠️ The reply settings go on each post, because Meta does not say that a reply inherits them.
  it "limits the replies of each Threads post, and shares the first one only" do
    all = settings(threads: { reply: "mentioned_only", review: "1", instagram: "1" })
    each_post = { "reply_control" => "mentioned_only", "review_replies" => true }

    expect(payloads(all, "threads")).to eq([ each_post.merge("share_to_instagram" => true), each_post ])
  end

  it "refuses each value that the page does not offer" do
    [ { bluesky: { reply: "x" } }, { bluesky: { reply: "some", who: %w[followers x] } }, { bluesky: { quotes: "x" } },
      { mastodon: { visibility: "direct" } }, { mastodon: { quotes: "x" } },
      { threads: { reply: "parent_post_author_only" } }, { threads: { review: "x" } }, { threads: { instagram: "x" } },
      { threads: { reply: { a: "b" } } } ].each do |raw|
      expect(settings(**raw)).not_to be_valid, raw.inspect
    end
  end
end
