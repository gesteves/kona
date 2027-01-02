require "rails_helper"

RSpec.describe ScheduledPost do
  include ActiveSupport::Testing::TimeHelpers

  let(:time) { Time.utc(2027, 1, 2, 18) }
  let(:thread) { [ { "key" => "3aaa", "text" => "Read [my report](https://example.com)", "photos" => [ {}, {} ] }, { "key" => "3bbb", "text" => "Two" } ] }
  let(:entries) { [] }

  before { allow(Sidekiq::ScheduledSet).to receive(:new) { entries } }

  def entry(job, items, at: time, delete: 1)
    instance_double(Sidekiq::SortedEntry, klass: job.name, args: [ items ], at: at, delete: delete)
  end

  it "makes one post from the jobs of its networks, in the order of the networks" do
    entries.push(entry(ThreadsPostJob, thread), entry(MastodonPostJob, thread), entry(BlueskyPostJob, thread))

    post = described_class.all.sole
    expect(post).to have_attributes(id: "3aaa", at: time, story?: false, photo_count: 2, text: "Read my report")
    expect(post.networks).to eq(SocialNetwork.all.map(&:name))
  end

  it "gives the next one first, and ignores each other job" do
    entries.push(entry(BlueskyPostJob, thread), entry(InstagramStoriesPostJob, [ { "key" => "story" } ], at: time - 1.hour),
                 instance_double(Sidekiq::SortedEntry, klass: "SiteBuildJob", args: [ "x" ], at: time))

    expect(described_class.all.map(&:id)).to eq(%w[story 3aaa])
  end

  it "presents a story" do
    entries.push(entry(InstagramStoriesPostJob, [ { "key" => "a" }, { "key" => "b" } ]))

    expect(described_class.find("a")).to have_attributes(story?: true, text: "", photo_count: 2, networks: [ I18n.t("admin.networks.instagram") ])
  end

  it "cancels each job of a post" do
    entries.push(entry(BlueskyPostJob, thread), entry(ThreadsPostJob, thread))

    expect(described_class.find("3aaa").cancel).to be(true)
    expect(entries).to all(have_received(:delete))
    expect(BlueskyPostJob.jobs).to be_empty
  end

  it "gives the networks whose job it removed, for an edit" do
    entries.push(entry(BlueskyPostJob, thread, delete: 0), entry(ThreadsPostJob, thread))

    expect(described_class.find("3aaa").withdraw).to eq(%w[threads])
  end

  it "has an edit while its draft is there, and each action removes that draft" do
    draft = instance_double(SocialDraft, posts: [ { text: "Hi", link: "", photos: [] } ], mention_rows: [], topic: "",
                            settings: SocialSettings.new)
    entries.push(entry(BlueskyPostJob, thread))
    post = described_class.find("3aaa")
    expect(post).not_to be_editable

    %i[cancel post_now withdraw].each do |action|
      ScheduledDraft.save("3aaa", draft, networks: %w[bluesky], at: 2.hours.from_now)
      expect(post).to be_editable
      expect($redis.ttl("#{ScheduledDraft::KEY_PREFIX}3aaa")).to be_within(5).of(2.hours.to_i)
      post.public_send(action)
      expect(post).not_to be_editable
    end
  end

  # ⚠️ Bluesky dates a post from its key, thus the old key would put a date in the future on it.
  it "posts now with new keys, which all the networks share" do
    entries.push(entry(BlueskyPostJob, thread), entry(ThreadsPostJob, thread))

    expect(described_class.find("3aaa").post_now).to be(true)

    payloads = [ BlueskyPostJob, ThreadsPostJob ].map { |job| job.jobs.sole["args"].first }
    keys = payloads.first.pluck("key")
    expect(payloads.uniq.length).to eq(1)
    expect(keys.uniq.length).to eq(2)
    expect(keys & %w[3aaa 3bbb]).to be_empty
    expect(payloads.first.pluck("text")).to eq(thread.pluck("text"))
  end

  it "keeps the keys of a story" do
    entries.push(entry(InstagramStoriesPostJob, [ { "key" => "a" } ]))
    described_class.find("a").post_now

    expect(InstagramStoriesPostJob.jobs.sole["args"]).to eq([ [ { "key" => "a" } ] ])
  end

  # ⚠️ Redis answers 0 for a job that is gone, and 0 is true in Ruby.
  it "does not post a job that Sidekiq took a moment before" do
    entries.push(entry(BlueskyPostJob, thread, delete: 0), entry(ThreadsPostJob, thread, delete: 0))
    post = described_class.find("3aaa")

    expect(post.post_now).to be(false)
    expect(post.cancel).to be(false)
    expect(BlueskyPostJob.jobs + ThreadsPostJob.jobs).to be_empty
  end
end
