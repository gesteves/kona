require "rails_helper"

describe StandardSite do
  subject(:client) { described_class.new }

  let(:publication_uri) { "at://did:plc:abc123/site.standard.publication/self" }

  # A new instance has no session, thus the record builders never use the network.
  # upload_image_blob returns early when there is no access token.
  let(:site) do
    {
      "title" => "Given to Tri",
      "meta_description" => "A triathlon training & racing blog.",
      "logo" => { "url" => "//images.ctfassets.net/x/y/z/avatar.png", "content_type" => "image/png" }
    }
  end

  let(:post) do
    {
      "sys" => { "id" => "6L1asJJq4umcGEvD0hfqxE" },
      "title" => "Ironman updates their competition rules for 2026",
      "slug" => "ironman-competition-rules-2026",
      "summary" => nil,
      "intro" => "Some **bold** intro with a [link](https://example.com).",
      "body" => "The body of the post.",
      "entry_type" => "Short",
      "draft" => false,
      "published_at" => "2026-02-24T15:00:00.000-07:00",
      "updated_at" => "2026-02-24T22:07:58.616Z",
      "path" => "/2026/02/24/ironman-competition-rules-2026/",
      "contentful_metadata" => { "tags" => [ { "id" => "ironman", "name" => "Ironman" }, { "id" => "news", "name" => "News" } ] }
    }
  end

  before do
    stub_env("SITE_URL" => "https://www.giventotri.com")
  end

  describe "#list_record_rkeys" do
    def page(rkeys, cursor)
      instance_double(HTTParty::Response, success?: true, code: 200,
                                          body: { records: rkeys.map { |k| { uri: "at://did/site.standard.document/#{k}" } }, cursor: cursor }.to_json)
    end

    it "follows the cursor to the end" do
      pages = [ page(%w[a b], "c1"), page(%w[c], nil) ]
      allow(HTTParty).to receive(:get) { pages.shift }

      expect(client.send(:list_record_rkeys, "site.standard.document")).to eq(%w[a b c])
    end

    # ⚠️ A backfill runs this. A PDS that answers with the same cursor for all time must not make
    # the loop grow the list until the worker runs out of memory.
    it "stops at a cursor that repeats, and at the page limit" do
      allow(HTTParty).to receive(:get).and_return(page(%w[a], "same"))
      expect(client.send(:list_record_rkeys, "site.standard.document")).to eq(%w[a a])

      pages = 0
      allow(HTTParty).to receive(:get) { page(%w[a], "c#{pages += 1}") }
      expect(client.send(:list_record_rkeys, "site.standard.document").length).to eq(described_class::MAX_LIST_PAGES)
    end
  end

  describe "#build_publication_record" do
    subject(:record) { client.build_publication_record(site) }

    it "sets the lexicon type and the discovery preference" do
      expect(record["$type"]).to eq("site.standard.publication")
      expect(record["preferences"]).to eq("showInDiscover" => true)
    end

    it "uses the production root URL without a trailing slash" do
      expect(record["url"]).to eq("https://www.giventotri.com")
    end

    it "carries the name and a plain-text description" do
      expect(record["name"]).to eq("Given to Tri")
      expect(record["description"]).to eq("A triathlon training & racing blog.")
    end

    it "carries a basic theme with all four required colors" do
      expect(record["basicTheme"]).to include("$type" => "site.standard.theme.basic")
      expect(record["basicTheme"].keys).to contain_exactly(
        "$type", "background", "foreground", "accent", "accentForeground"
      )
    end

    # These values are in the test, thus a change to the palette is a change that you see in the
    # diff. They are the same as the light-mode tokens of web in
    # web/source/stylesheets/base/_props.scss.
    {
      "background" => [ 255, 255, 255 ],
      "foreground" => [ 41, 41, 41 ],
      "accent" => [ 191, 2, 34 ],
      "accentForeground" => [ 250, 250, 250 ]
    }.each do |role, (r, g, b)|
      it "renders #{role} as rgb(#{r}, #{g}, #{b})" do
        expect(record.dig("basicTheme", role)).to eq(
          "$type" => "site.standard.theme.color#rgb", "r" => r, "g" => g, "b" => b
        )
      end
    end

    it "omits the icon when no blob is supplied" do
      expect(record).not_to have_key("icon")
    end

    it "includes the icon when a blob is supplied" do
      blob = { "$type" => "blob", "ref" => { "$link" => "bafy" } }
      record = client.build_publication_record(site, icon: blob)
      expect(record["icon"]).to eq(blob)
    end
  end

  describe "#build_document_record" do
    subject(:record) { client.build_document_record(post, publication_uri) }

    it "sets the lexicon type and points at the publication" do
      expect(record["$type"]).to eq("site.standard.document")
      expect(record["site"]).to eq(publication_uri)
    end

    it "normalizes the path to the canonical page URL (trailing slash kept)" do
      expect(record["path"]).to eq("/2026/02/24/ironman-competition-rules-2026/")
    end

    it "emits RFC3339 UTC timestamps" do
      expect(record["publishedAt"]).to eq("2026-02-24T22:00:00.000Z")
      expect(record["updatedAt"]).to eq("2026-02-24T22:07:58.616Z")
    end

    it "removes the HTML tags of the title and decodes its entities" do
      post["title"] = %(<abbr title="Professional Triathletes Organisation">PTO</abbr> &amp; St. George T100)

      expect(client.build_document_record(post, publication_uri)["title"]).to eq("PTO & St. George T100")
    end

    it "derives a plain-text description from the intro when no summary is set" do
      expect(record["description"]).to eq("Some bold intro with a link.")
    end

    it "strips markdown from the textContent" do
      expect(record["textContent"]).to eq("Some bold intro with a link. The body of the post.")
    end

    # ⚠️ `tags` has a limit for EACH item (maxGraphemes 128), and nothing capped one. A long tag
    # makes the full record invalid, thus one tag would take the whole document away with it.
    it "cuts a tag to the limit of the lexicon and drops one that is empty" do
      post["contentful_metadata"] = { "tags" => [ { "name" => "é" * 140 }, { "name" => "  " }, { "name" => "Ironman" } ] }

      tags = client.build_document_record(post, publication_uri)["tags"]

      expect(tags.length).to eq(2)
      expect(tags.first.scan(/\X/).length).to eq(described_class::MAX_TAG_GRAPHEMES)
      expect(tags.last).to eq("Ironman")
    end

    it "maps tag names without hashtags" do
      expect(record["tags"]).to eq(%w[Ironman News])
    end

    it "omits the cover image when no blob is supplied" do
      expect(record).not_to have_key("coverImage")
    end

    it "includes the cover image when a blob is supplied" do
      blob = { "$type" => "blob", "ref" => { "$link" => "bafy" } }
      record = client.build_document_record(post, publication_uri, cover_image: blob)
      expect(record["coverImage"]).to eq(blob)
    end

    it "prefers an explicit summary over the intro" do
      record = client.build_document_record(post.merge("summary" => "A short summary."), publication_uri)
      expect(record["description"]).to eq("A short summary.")
    end
  end

  describe "#publishable_posts" do
    let(:posts) do
      [
        post,
        post.merge("slug" => "a-draft", "draft" => true),
        post.merge("slug" => "a-page", "entry_type" => "Page"),
        post.merge("slug" => "an-article", "entry_type" => "Article")
      ]
    end

    it "keeps only non-draft articles and shorts" do
      slugs = client.publishable_posts(posts).map { |a| a["slug"] }
      expect(slugs).to contain_exactly("ironman-competition-rules-2026", "an-article")
    end
  end

  describe "the publication record key" do
    it "is a valid 13-character TID, not the literal 'self'" do
      expect(StandardSite::PUBLICATION_RKEY).to eq("73k3tsvpuwib6")
      expect(StandardSite::PUBLICATION_RKEY).to match(/\A[234567abcdefghij][234567abcdefghijklmnopqrstuvwxyz]{12}\z/)
    end

    it "builds the publication URI from the TID" do
      expect(StandardSite.publication_uri("did:plc:abc")).to eq("at://did:plc:abc/site.standard.publication/73k3tsvpuwib6")
    end
  end

  describe "#document_rkey" do
    # This test has the exact TID for the sys.id of the example, and the matching spec of web has it
    # too. Thus the two apps always agree: the AT URI in the <link> must be the same as the record
    # that the app publishes.
    it "derives a valid 13-character TID from the Contentful sys.id" do
      rkey = client.document_rkey("6L1asJJq4umcGEvD0hfqxE")
      expect(rkey).to eq("3446ygrm3x4bk")
      expect(rkey).to match(/\A[234567abcdefghij][234567abcdefghijklmnopqrstuvwxyz]{12}\z/)
    end

    it "is stable for the same sys.id and distinct for different ones" do
      expect(client.document_rkey("6navMJAmcxXgFwFr0KxgOz")).to eq(client.document_rkey("6navMJAmcxXgFwFr0KxgOz"))
      expect(client.document_rkey("6navMJAmcxXgFwFr0KxgOz")).not_to eq(client.document_rkey("6L1asJJq4umcGEvD0hfqxE"))
    end
  end

  describe "#rkeys_to_prune" do
    it "returns existing rkeys that are not in the current set" do
      expect(client.rkeys_to_prune(%w[a b c], %w[b])).to eq(%w[a c])
    end

    it "returns nothing when every existing record is still current" do
      expect(client.rkeys_to_prune(%w[a b], %w[a b c])).to eq([])
    end

    it "handles empty inputs" do
      expect(client.rkeys_to_prune([], %w[a])).to eq([])
    end
  end

  describe "#document_fingerprint" do
    subject(:fingerprint) { client.document_fingerprint(post, publication_uri) }

    it "is stable for identical posts" do
      expect(fingerprint).to eq(client.document_fingerprint(post.dup, publication_uri))
    end

    it "changes when the publication URI changes" do
      other = client.document_fingerprint(post, "at://did:plc:other/site.standard.publication/self")
      expect(fingerprint).not_to eq(other)
    end

    {
      "title" => "A different title",
      "updated_at" => "2026-03-01T00:00:00.000Z",
      "body" => "A completely different body."
    }.each do |field, value|
      it "changes when #{field} changes" do
        expect(fingerprint).not_to eq(client.document_fingerprint(post.merge(field => value), publication_uri))
      end
    end

    it "changes when a tag changes" do
      changed = post.merge("contentful_metadata" => { "tags" => [ { "id" => "racing", "name" => "Racing" } ] })
      expect(fingerprint).not_to eq(client.document_fingerprint(changed, publication_uri))
    end

    it "changes when the cover image source changes" do
      changed = post.merge("cover_image" => { "url" => "//images.ctfassets.net/a/b/c/new.jpg", "content_type" => "image/jpeg" })
      expect(fingerprint).not_to eq(client.document_fingerprint(changed, publication_uri))
    end
  end

  describe "#publication_fingerprint" do
    subject(:fingerprint) { client.publication_fingerprint(site) }

    it "is stable for identical site data" do
      expect(fingerprint).to eq(client.publication_fingerprint(site.dup))
    end

    {
      "title" => "A New Name",
      "meta_description" => "A different description."
    }.each do |field, value|
      it "changes when #{field} changes" do
        expect(fingerprint).not_to eq(client.publication_fingerprint(site.merge(field => value)))
      end
    end

    it "changes when the logo source changes" do
      changed = site.merge("logo" => { "url" => "//images.ctfassets.net/x/y/z/new-avatar.png", "content_type" => "image/png" })
      expect(fingerprint).not_to eq(client.publication_fingerprint(changed))
    end
  end

  describe "#article_tags (taxonomy concepts)" do
    def raw(*concept_ids)
      { contentfulMetadata: { concepts: concept_ids.map { |id| { id: id } } } }
    end

    it "resolves concept ids to names via TaxonomyConcepts, in order" do
      allow_any_instance_of(TaxonomyConcepts).to receive(:names).and_return(
        "ironman-703" => "Ironman 70.3", "ironman-703-coeur-dalene" => "Ironman 70.3 Coeur d’Alene"
      )
      expect(client.send(:article_tags, raw("ironman-703", "ironman-703-coeur-dalene"))).to eq([
        { "id" => "ironman-703", "name" => "Ironman 70.3" },
        { "id" => "ironman-703-coeur-dalene", "name" => "Ironman 70.3 Coeur d’Alene" }
      ])
    end

    it "drops concept ids the taxonomy doesn't know" do
      allow_any_instance_of(TaxonomyConcepts).to receive(:names).and_return("known" => "Known")
      expect(client.send(:article_tags, raw("known", "missing"))).to eq([ { "id" => "known", "name" => "Known" } ])
    end

    it "returns [] when the article has no concepts" do
      expect(client.send(:article_tags, raw)).to eq([])
    end

    it "returns [] when no concept name resolves" do
      allow_any_instance_of(TaxonomyConcepts).to receive(:names).and_return({})
      expect(client.send(:article_tags, raw("ironman-703"))).to eq([])
    end
  end

  describe "#backfill" do
    # A raw CDA article item with symbol keys, as fetch_all_articles returns it.
    # A publishedVersion means that it is not a draft. A body means that it is an Article, thus the
    # app can publish it.
    def raw_article(id, published_version: 3)
      {
        sys: { id: id, publishedVersion: published_version, publishedAt: "2026-02-24T22:07:58.616Z",
               firstPublishedAt: "2026-02-24T15:00:00.000-07:00" },
        title: "Title #{id}", slug: "slug-#{id}", summary: nil, intro: "Intro", body: "Body",
        coverImage: nil, contentfulMetadata: { concepts: [] }
      }
    end

    before do
      # This stubs the network. The test covers the control code of the backfill and the jobs that
      # it adds to the queue.
      allow(client).to receive(:connected?).and_return(true)
      allow(client).to receive(:create_session).and_return(true)
      allow(client).to receive(:fetch_site).and_return(site)
      allow(client).to receive(:do_sync_publication)
      allow(client).to receive(:prune_legacy_publication)
      allow(client).to receive(:prune_documents).and_return(0)
      allow(client).to receive(:own_repo?).and_return(true)
    end

    # ⚠️ The check must come BEFORE `#do_sync_publication`, which puts the URL of this site into the
    # publication record. A check after it reads what we wrote, thus it can never fail, and the
    # publication of the other site is already gone. This example does not replace `#own_repo?`.
    context "when the repo belongs to another site" do
      before do
        allow(client).to receive(:own_repo?).and_call_original
        allow(HTTParty).to receive(:get)
          .with(a_string_including("com.atproto.repo.getRecord"), anything)
          .and_return(instance_double(HTTParty::Response, success?: true,
                                      body: { value: { url: "https://someone-else.example" } }.to_json))
        allow(client).to receive(:fetch_all_articles).and_return([ raw_article("AAA111") ])
      end

      it "writes no publication record and adds no job" do
        expect(client).not_to receive(:do_sync_publication)
        expect(client).not_to receive(:prune_documents)

        expect(client.backfill).to eq(:skipped)
        expect(StandardSiteSyncJob.jobs).to be_empty
      end
    end

    it "enqueues one document sync job per publishable post (skipping drafts) and still prunes" do
      allow(client).to receive(:fetch_all_articles).and_return([
        raw_article("AAA111"), raw_article("BBB222"),
        raw_article("DRAFT0", published_version: nil) # draft ⇒ excluded
      ])

      expect(client).to receive(:prune_documents).with(array_including(kind_of(String))).and_return(0)
      client.backfill

      expect(StandardSiteSyncJob).to have_enqueued_sidekiq_job("sync_document", "AAA111")
      expect(StandardSiteSyncJob).to have_enqueued_sidekiq_job("sync_document", "BBB222")
      expect(StandardSiteSyncJob.jobs.size).to eq(2)
    end

    # ⚠️ A PDS counts the writes of an account: 3 points for a make against 5,000 each hour is 1,666
    # records each hour. The corpus is small today and it grows, thus the jobs are spaced.
    it "spaces the sync jobs to stay inside the write budget" do
      allow(client).to receive(:fetch_all_articles).and_return([
        raw_article("AAA111"), raw_article("BBB222"), raw_article("CCC333")
      ])

      client.backfill

      queued = StandardSiteSyncJob.jobs.map { |job| job["at"] }.compact.sort
      expect(queued.length).to eq(2) # the first one goes out at once
      expect((queued.last - queued.first).round).to eq(AtProto.seconds_between_writes.round)
    end

    it "does not prune (or enqueue) when the article fetch fails" do
      allow(client).to receive(:fetch_all_articles).and_return(nil)
      expect(client).not_to receive(:prune_documents)

      client.backfill

      expect(StandardSiteSyncJob.jobs).to be_empty
    end

    # ⚠️ PUBLICATION_RKEY is tid("self"), thus each installation of this code writes the publication
    # at the SAME record key. Two sites that share one account overwrite each other's publication
    # and then delete each other's documents as orphans, and a document names no site of its own.
    it "does not prune a repo whose publication belongs to another site" do
      allow(client).to receive(:fetch_all_articles).and_return([ raw_article("AAA111") ])
      allow(client).to receive(:own_repo?).and_return(false)
      expect(client).not_to receive(:prune_documents)

      expect(client.backfill).to eq(:skipped)
    end
  end

  describe "#own_repo?" do
    def stub_publication(value)
      allow(HTTParty).to receive(:get)
        .with(a_string_including("com.atproto.repo.getRecord"), anything)
        .and_return(value)
    end

    def record_response(url)
      instance_double(HTTParty::Response, success?: true, body: { value: { url: url } }.to_json)
    end

    it "is true for a repo whose publication names this site" do
      stub_publication(record_response("https://www.giventotri.com/"))

      expect(client.send(:own_repo?)).to be(true)
    end

    it "is true for a repo with no publication record yet" do
      stub_publication(instance_double(HTTParty::Response, success?: false, code: 404, body: ""))

      expect(client.send(:own_repo?)).to be(true)
    end

    it "is false for a repo whose publication names another site" do
      stub_publication(record_response("https://someone-else.example"))

      expect(client.send(:own_repo?)).to be(false)
    end
  end

  # ⚠️ This is the ONE example that does not replace `#create_session`. `StandardSite` has a method
  # of that name, and `AtProto` had one also: the call inside `open_session` went to the copy of
  # this class, which called `open_session` again, thus a cold cache made a loop with no end. Each
  # other example here replaces the method, thus nothing found it. The `AtProto` half is now
  # `#open_new_session`.
  describe "#create_session" do
    subject(:client) do
      described_class.new(credentials: BlueskyCredentials::Credentials.new(handle: "me.bsky.social", app_password: "pw"))
    end

    def stub_session(response)
      allow(HTTParty).to receive(:post)
        .with(a_string_including("com.atproto.server.createSession"), anything)
        .and_return(response)
    end

    it "opens one session against the PDS when the cache is empty" do
      stub_session(instance_double(HTTParty::Response, success?: true,
                                                       body: { accessJwt: "jwt", did: "did:plc:abc123" }.to_json))

      expect(client.send(:create_session)).to be(true)
      expect(HTTParty).to have_received(:post)
        .with(a_string_including("com.atproto.server.createSession"), anything).once
      expect($redis.get(StandardSite::DID_CACHE_KEY)).to eq("did:plc:abc123")
    end

    it "reports a failure rather than trying for ever when the PDS refuses the pair" do
      stub_session(instance_double(HTTParty::Response, success?: false, code: 401, body: "no"))

      expect(client.send(:create_session)).to be(false)
    end
  end

  describe "#connect!" do
    let(:client) do
      described_class.new(credentials: BlueskyCredentials::Credentials.new(handle: "me.bsky.social", app_password: "pw"))
    end
    let(:publication_fingerprint_field) do
      "#{StandardSite::PUBLICATION_COLLECTION}:#{StandardSite::PUBLICATION_RKEY}"
    end

    it "stores the credentials once a session opens" do
      allow(client).to receive(:create_session).and_return(true)

      expect(client.connect!).to be(true)
      expect(BlueskyCredentials.fetch.handle).to eq("me.bsky.social")
    end

    it "stores nothing when the session fails" do
      allow(client).to receive(:create_session).and_return(false)

      expect(client.connect!).to be(false)
      expect(BlueskyCredentials.stored?).to be(false)
    end

    it "stores nothing without both halves of a pair" do
      blank = described_class.new(
        credentials: BlueskyCredentials::Credentials.new(handle: "me.bsky.social", app_password: nil)
      )

      expect(blank.connect!).to be(false)
      expect(BlueskyCredentials.stored?).to be(false)
    end

    # ⚠️ A document fingerprint includes the at:// URI of the publication, which has the DID. Thus
    # each document fingerprint becomes invalid by itself when the account changes. The fingerprint
    # of the publication record does not. An old one would report :unchanged for all time and never
    # sync to the new repo.
    it "drops the publication fingerprint when the account changed" do
      $redis.set(StandardSite::DID_CACHE_KEY, "did:plc:old")
      $redis.hset(StandardSite::FINGERPRINTS_KEY, publication_fingerprint_field, "stale")
      allow(client).to receive(:create_session) do
        client.instance_variable_set(:@did, "did:plc:new")
        true
      end

      client.connect!

      expect($redis.hget(StandardSite::FINGERPRINTS_KEY, publication_fingerprint_field)).to be_nil
    end

    it "keeps the publication fingerprint when reconnecting the same account" do
      $redis.set(StandardSite::DID_CACHE_KEY, "did:plc:same")
      $redis.hset(StandardSite::FINGERPRINTS_KEY, publication_fingerprint_field, "current")
      allow(client).to receive(:create_session) do
        client.instance_variable_set(:@did, "did:plc:same")
        true
      end

      client.connect!

      expect($redis.hget(StandardSite::FINGERPRINTS_KEY, publication_fingerprint_field)).to eq("current")
    end
  end

  describe "#disconnect!" do
    # ⚠️ The DID is public data and not a credential, and GET /api/standard-site supplies the
    # verification <link> tags on each page of the static site.
    it "forgets the credentials but leaves the cached DID alone" do
      BlueskyCredentials.store(handle: "me.bsky.social", app_password: "pw")
      $redis.set(StandardSite::DID_CACHE_KEY, "did:plc:abc")

      described_class.new.disconnect!

      expect(BlueskyCredentials.stored?).to be(false)
      expect($redis.get(StandardSite::DID_CACHE_KEY)).to eq("did:plc:abc")
    end
  end

  describe "deleting a document record" do
    let(:entry_id) { "6L1asJJq4umcGEvD0hfqxE" }
    let(:rkey) { client.document_rkey(entry_id) }

    before do
      allow(client).to receive(:connected?).and_return(true)
      allow(client).to receive(:create_session).and_return(true)
      allow(client).to receive(:forget_fingerprint)
    end

    # Each record key in the two standard.site lexicons is a TID, thus a Contentful sys.id can never
    # be one. With the raw id, the code deletes a key that does not exist and reports a success, and
    # the true record stays on the PDS until the next backfill removes it.
    it "addresses the record by its TID rkey, never the raw Contentful id" do
      expect(client).to receive(:delete_record).with(StandardSite::DOCUMENT_COLLECTION, rkey).and_return(true)

      client.delete_document(entry_id)
    end

    it "deletes by TID rkey when a published entry becomes unpublishable" do
      allow(client).to receive(:eligible?).and_return(true)
      allow(client).to receive(:fetch_article).and_return({ title: "Draft" })
      allow(client).to receive(:decorate_post).and_return({ "title" => "Draft" })
      allow(client).to receive(:publishable_posts).and_return([])
      expect(client).to receive(:delete_record).with(StandardSite::DOCUMENT_COLLECTION, rkey).and_return(true)

      expect(client.sync_document(entry_id)).to eq(:deleted)
    end

    # ⚠️ A short Contentful failure during a publish must not delete the record. The job ends with
    # success after a delete, thus nothing would retry it, and the record stays gone.
    it "raises (so Sidekiq retries) and deletes nothing when Contentful gives no answer" do
      allow(client).to receive(:eligible?).and_return(true)
      allow(client).to receive(:sleep)
      allow(client).to receive(:query_contentful).and_return(nil)
      expect(client).not_to receive(:delete_record)

      expect { client.sync_document(entry_id) }.to raise_error(StandardSite::ContentfulUnavailable)
    end

    it "deletes the record when Contentful answers with no such entry" do
      allow(client).to receive(:eligible?).and_return(true)
      allow(client).to receive(:sleep)
      allow(client).to receive(:query_contentful).and_return({ articles: { items: [] } })
      expect(client).to receive(:delete_record).with(StandardSite::DOCUMENT_COLLECTION, rkey).and_return(true)

      expect(client.sync_document(entry_id)).to eq(:deleted)
    end

    it "syncs the record when Contentful answers after a failed attempt" do
      post = { "title" => "Published" }
      allow(client).to receive(:eligible?).and_return(true)
      allow(client).to receive(:sleep)
      allow(client).to receive(:query_contentful).and_return(nil, { articles: { items: [ { title: "Published" } ] } })
      allow(client).to receive(:decorate_post).and_return(post)
      allow(client).to receive(:publishable_posts).and_return([ post ])
      allow(client).to receive(:do_sync_document).and_return(:synced)
      expect(client).not_to receive(:delete_record)

      expect(client.sync_document(entry_id)).to eq(:synced)
    end

    # A failure that the code catches would also remove the fingerprint, thus nothing would find the
    # record that stays on the PDS.
    it "raises (so Sidekiq retries) and keeps the fingerprint when the PDS rejects the delete" do
      allow(client).to receive(:delete_record).and_return(false)
      expect(client).not_to receive(:forget_fingerprint)

      expect { client.delete_document(entry_id) }.to raise_error(/could not delete document/)
    end
  end

  # ⚠️ A job that ends with no error gets no retry, and nothing else repairs the record.
  describe "a sync that fails" do
    let(:entry_id) { "6L1asJJq4umcGEvD0hfqxE" }

    before do
      allow(client).to receive_messages(connected?: true, create_session: true, fetch_article: { title: "A" },
                                        decorate_post: post, fetch_site: site)
    end

    it "raises when the PDS opens no session" do
      allow(client).to receive(:create_session).and_return(false)

      expect { client.sync_document(entry_id) }.to raise_error(StandardSite::SyncFailed)
      expect { client.delete_document(entry_id) }.to raise_error(StandardSite::SyncFailed)
      expect { client.sync_publication }.to raise_error(StandardSite::SyncFailed)
    end

    it "raises when the PDS refuses the record, and keeps no fingerprint" do
      allow(client).to receive(:put_record).and_return(nil)

      expect { client.sync_document(entry_id) }.to raise_error(StandardSite::SyncFailed)
      expect { client.sync_publication }.to raise_error(StandardSite::SyncFailed)
      expect($redis.exists?(StandardSite::FINGERPRINTS_KEY)).to be(false)
    end

    it "raises when the entry has concepts and the taxonomy is not available" do
      item = { contentfulMetadata: { concepts: [ { id: "ironman-703" } ] } }
      allow(client).to receive(:fetch_article).and_return(item)
      allow_any_instance_of(TaxonomyConcepts).to receive(:names).and_return({})

      expect(client).not_to receive(:put_record)
      expect { client.sync_document(entry_id) }.to raise_error(StandardSite::SyncFailed, /taxonomy/)
    end

    it "skips, and does not raise, with no credentials" do
      allow(client).to receive(:connected?).and_return(false)

      expect(client.sync_document(entry_id)).to eq(:skipped)
    end
  end

  # ⚠️ The fingerprint comes from the source URL of the picture. Thus a record that went out without
  # its picture must not keep one, or each later sync answers :unchanged.
  describe "a picture that does not upload" do
    let(:covered) { post.merge("cover_image" => { "url" => "https://images.test/a.png", "content_type" => "image/png" }) }

    before { allow(client).to receive(:put_record).and_return({ "cid" => "x" }) }

    def sync(document) = client.send(:do_sync_document, document, "rkey", publication_uri)

    it "writes the record again at the next sync, until the picture is there" do
      allow(client).to receive(:upload_image_blob).and_return(nil)
      expect([ sync(covered), sync(covered) ]).to eq(%i[synced synced])

      allow(client).to receive(:upload_image_blob).and_return({ "ref" => "blob" })
      expect([ sync(covered), sync(covered) ]).to eq(%i[synced unchanged])
    end

    it "keeps the fingerprint of an entry with no picture" do
      allow(client).to receive(:upload_image_blob).and_return(nil)

      expect([ sync(post), sync(post) ]).to eq(%i[synced unchanged])
    end

    it "does the same for the icon of the publication" do
      allow(client).to receive(:upload_image_blob).and_return(nil)

      expect(Array.new(2) { client.send(:do_sync_publication, site) }).to eq(%i[synced synced])
    end
  end
end
