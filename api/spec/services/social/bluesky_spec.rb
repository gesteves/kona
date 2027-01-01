require "rails_helper"

RSpec.describe Bluesky do
  let(:credentials) { BlueskyCredentials::Credentials.new(handle: "me.bsky.social", app_password: "pw") }
  subject(:service) { described_class.new(credentials: credentials) }

  let(:session_body) do
    { accessJwt: "jwt", did: "did:plc:abc",
      didDoc: { service: [ { id: "#atproto_pds", serviceEndpoint: "https://pds.test" } ] } }.to_json
  end

  def stub_session
    allow(HTTParty).to receive(:post)
      .with(a_string_including("com.atproto.server.createSession"), anything)
      .and_return(instance_double(HTTParty::Response, success?: true, body: session_body))
  end

  # Captures the record that putRecord sent, so an example can read it.
  def stub_put_record
    allow(HTTParty).to receive(:post)
      .with(a_string_including("com.atproto.repo.putRecord"), anything) do |_url, options|
        @sent = JSON.parse(options[:body])
        # putRecord answers with the reference of the record that it wrote.
        body = { uri: "at://did:plc:abc/#{@sent['collection']}/#{@sent['rkey']}", cid: "bafypost" }
        instance_double(HTTParty::Response, success?: true, body: body.to_json, code: 200)
      end
  end

  describe ".tid_time" do
    it "reads the time that new_tid encoded, to the millisecond" do
      tid = described_class.new_tid
      expect(described_class.tid_time(tid)).to be_within(0.01).of(Time.now)
    end

    it "gives nil for a value that is not a TID" do
      expect(described_class.tid_time("not-a-tid")).to be_nil
      expect(described_class.tid_time(nil)).to be_nil
    end
  end

  describe ".post_length" do
    # ⚠️ Bluesky counts graphemes. `String#length` gives UTF-16 code units, thus it counts one
    # emoji as 2 or more. social_controller.js counts the same way with Intl.Segmenter.
    it "counts one emoji as one character" do
      expect(described_class.post_length("👍")).to eq(1)
      expect(described_class.post_length("👨‍👩‍👧‍👦")).to eq(1)
    end

    it "counts a combining accent with its letter" do
      expect(described_class.post_length("é")).to eq(1)
    end
  end

  # ⚠️ The count measures what the RECORD will hold. The address of a link is in a facet, thus a
  # count of the words that the owner typed would refuse a draft that Bluesky takes.
  describe ".post_length with a Markdown link" do
    it "counts the words of a link and not its address" do
      expect(described_class.post_length("Read [my post](https://example.test/a) today")).to eq(18)
    end

    it "counts nothing for a definition line" do
      expect(described_class.post_length("Read [my post][a]\n\n[a]: https://example.test/a")).to eq(12)
    end

    # A draft that a count of the raw words would refuse, and that Bluesky takes.
    it "takes a draft whose Markdown is longer than the limit" do
      draft = "#{'a' * 280} [words](https://example.test/#{'b' * 100})"

      expect(described_class.post_length(draft)).to eq(286)
      expect(described_class.valid_post_length?(draft)).to be(true)
    end
  end

  describe ".valid_post_length?" do
    it "refuses an empty post and one past the limit" do
      expect(described_class.valid_post_length?("")).to be(false)
      expect(described_class.valid_post_length?("a" * 301)).to be(false)
    end

    it "accepts a post at the limit" do
      expect(described_class.valid_post_length?("a" * 300)).to be(true)
    end

    # The admin page and this service must refuse the same drafts.
    it "uses the same limit as the admin page" do
      expect(described_class::MAX_GRAPHEMES).to eq(SocialPresenter::BODY_LIMIT)
    end
  end

  describe ".new_tid" do
    it "makes a 13-character key of the sortable alphabet" do
      expect(described_class.new_tid).to match(/\A[234567a-z]{13}\z/)
    end

    # ⚠️ A later post must sort after an earlier one, thus the key comes from the clock.
    it "grows over time" do
      first = described_class.new_tid
      sleep 0.002
      expect(described_class.new_tid).to be > first
    end
  end

  describe ".valid_post_length?" do
    # ⚠️ `app.bsky.feed.post#text` has a limit in graphemes AND a limit in bytes. A family emoji is
    # one grapheme and approximately 25 bytes, thus 250 of them pass the first and fail the second.
    it "refuses text that fits in the graphemes and not in the bytes" do
      text = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}" * 250

      expect(described_class.post_length(text)).to be <= described_class::MAX_GRAPHEMES
      expect(text.bytesize).to be > described_class::MAX_BYTES
      expect(described_class.valid_post_length?(text)).to be false
    end
  end

  describe "#post!" do
    before do
      stub_session
      stub_put_record
    end

    it "refuses when there are no credentials, with an error that no retry can correct" do
      service = described_class.new(credentials: BlueskyCredentials::Credentials.new(handle: nil, app_password: nil))

      expect { service.post!(rkey: "abc", text: "Hi") }.to raise_error(PermanentError, /not connected/)
    end

    # ⚠️ Each attempt must write the same bytes. A new createdAt gives a new CID, and the `parent`
    # of a reply that is already out then names a version that is gone.
    it "takes createdAt from the record key, thus each attempt writes the same record" do
      rkey = described_class.new_tid
      service.post!(rkey: rkey, text: "A long day.")
      first = @sent["record"]["createdAt"]

      service.post!(rkey: rkey, text: "A long day.")
      expect(@sent["record"]["createdAt"]).to eq(first)
      expect(Time.iso8601(first)).to be_within(1).of(Time.now)
    end

    it "refuses the post when the PDS answers with no cid, thus the next post cannot name it" do
      allow(HTTParty).to receive(:post)
        .with(a_string_including("com.atproto.repo.putRecord"), anything)
        .and_return(instance_double(HTTParty::Response, success?: true, body: { uri: "at://did:plc:abc/app.bsky.feed.post/3kabc" }.to_json, code: 200))
      allow(ErrorReporter).to receive(:report_upstream)

      expect { service.post!(rkey: "3kabc", text: "Hi") }.to raise_error(/refused the post/)
    end

    it "refuses a post past the limit before it opens a session" do
      expect { service.post!(rkey: "abc", text: "a" * 301) }.to raise_error(/longer than 300/)
      expect(HTTParty).not_to have_received(:post)
    end

    # ⚠️ It answers with the reference as well as the URL. The next post of a thread names this one
    # by its `uri` and its `cid`, and an at:// URI holds no CID.
    it "writes the post and answers with its reference and its public URL" do
      result = service.post!(rkey: "3kabc", text: "A long day.")

      expect(result["url"]).to eq("https://bsky.app/profile/me.bsky.social/post/3kabc")
      expect(result["uri"]).to eq("at://did:plc:abc/app.bsky.feed.post/3kabc")
      expect(result["cid"]).to eq("bafypost")
      expect(@sent["collection"]).to eq("app.bsky.feed.post")
      expect(@sent["rkey"]).to eq("3kabc")
      expect(@sent["record"]["text"]).to eq("A long day.")
      expect(@sent["record"]["langs"]).to eq([ "en-US" ])
    end

    # ⚠️ The PDS knows the app.bsky.* lexicons, thus it must check the record. standard.site sends
    # validate:false, because a PDS does not know its lexicons.
    it "lets the PDS validate the record" do
      service.post!(rkey: "3kabc", text: "Hi")

      expect(@sent).not_to have_key("validate")
    end

    describe "the gates" do
      let(:rkey) { described_class.new_tid }
      let(:uri) { "at://did:plc:abc/app.bsky.feed.post/#{rkey}" }

      # Captures each record that putRecord sent.
      # @param refuse [String, nil] A collection that the PDS refuses.
      def stub_records(refuse: nil)
        [].tap do |sent|
          allow(HTTParty).to receive(:post).with(a_string_including("com.atproto.repo.putRecord"), anything) do |_url, options|
            sent << JSON.parse(options[:body])
            collection = sent.last["collection"]
            http_response({ uri: "at://did:plc:abc/#{collection}/#{rkey}", cid: "bafy" }, success: collection != refuse,
                          code: collection == refuse ? 500 : 200)
          end
        end
      end

      def gates(**options)
        sent = stub_records
        service.post!(rkey: rkey, text: "Hi", **options)
        sent.drop(1)
      end

      it "writes none for the defaults" do
        expect(gates).to be_empty
      end

      it "writes a threadgate with the key and the time of its post" do
        gate = gates(replies: %w[followers following mentioned]).sole

        expect(gate).to include("collection" => "app.bsky.feed.threadgate", "rkey" => rkey)
        expect(gate["record"]).to eq(
          "$type" => "app.bsky.feed.threadgate", "post" => uri, "createdAt" => described_class.tid_time(rkey).utc.iso8601(3),
          "allow" => %w[followerRule followingRule mentionRule].map { |rule| { "$type" => "app.bsky.feed.threadgate##{rule}" } }
        )
      end

      # ⚠️ An `allow` that is absent lets anyone reply.
      it "writes an empty list for nobody" do
        expect(gates(replies: []).sole.dig("record", "allow")).to eq([])
      end

      it "writes a postgate that stops the quotes" do
        gate = gates(quotes: false).sole

        expect(gate).to include("collection" => "app.bsky.feed.postgate", "rkey" => rkey)
        expect(gate["record"]).to include("$type" => "app.bsky.feed.postgate", "post" => uri,
                                          "embeddingRules" => [ { "$type" => "app.bsky.feed.postgate#disableRule" } ])
      end

      # ⚠️ Without this, the post stays open to anyone and nothing says so.
      it "raises for a gate that fails, and a retry writes the same records" do
        allow(ErrorReporter).to receive(:report_upstream)
        write = -> { service.post!(rkey: rkey, text: "Hi", replies: [], quotes: false) }

        %w[app.bsky.feed.threadgate app.bsky.feed.postgate].each do |collection|
          stub_records(refuse: collection)
          expect(&write).to raise_error(/refused the #{collection}/)
        end

        first, second = Array.new(2) { stub_records.tap { write.call } }
        expect(first.length).to eq(3)
        expect(second).to eq(first)
      end
    end

    describe "the photos" do
      # Captures each blob that uploadBlob sent, in order.
      def stub_photo_uploads(fail_at: nil)
        uploads = []
        allow(HTTParty).to receive(:post)
          .with(a_string_including("com.atproto.repo.uploadBlob"), anything) do |_url, options|
            uploads << options
            if uploads.length == fail_at
              instance_double(HTTParty::Response, success?: false, code: 500, body: "")
            else
              instance_double(HTTParty::Response, success?: true, code: 200,
                              body: { blob: { "$type" => "blob", "ref" => uploads.length } }.to_json)
            end
          end
        uploads
      end

      def photo(alt = "A cat", width: 4, height: 3)
        { bytes: "\xFF\xD8jpeg".b, width: width, height: height, alt: alt }
      end

      it "makes an app.bsky.embed.images for four photos or fewer, with the alt and the ratio" do
        uploads = stub_photo_uploads

        service.post!(rkey: "3kabc", text: "Photos", photos: [ photo("A cat"), photo("", width: 3, height: 4) ])

        embed = @sent["record"]["embed"]
        expect(embed["$type"]).to eq("app.bsky.embed.images")
        expect(embed["images"].length).to eq(2)
        expect(embed["images"].first).to eq("image" => { "$type" => "blob", "ref" => 1 }, "alt" => "A cat",
                                            "aspectRatio" => { "width" => 4, "height" => 3 })
        expect(embed["images"].last["alt"]).to eq("")
        expect(embed["images"].last["aspectRatio"]).to eq("width" => 3, "height" => 4)
        expect(embed["images"].first).not_to have_key("$type")
        expect(uploads.length).to eq(2)
        expect(uploads.first[:headers]["Content-Type"]).to eq("image/jpeg")
        expect(uploads.first[:body]).to eq("\xFF\xD8jpeg".b)
      end

      it "keeps the images embed at exactly four photos" do
        stub_photo_uploads

        service.post!(rkey: "3kabc", text: "Photos", photos: Array.new(4) { photo })

        expect(@sent["record"]["embed"]["$type"]).to eq("app.bsky.embed.images")
      end

      # ⚠️ Each item of a gallery is a union member, thus it carries its `$type`.
      it "makes an app.bsky.embed.gallery for more than four photos" do
        stub_photo_uploads

        service.post!(rkey: "3kabc", text: "Photos", photos: Array.new(5) { photo })

        embed = @sent["record"]["embed"]
        expect(embed["$type"]).to eq("app.bsky.embed.gallery")
        expect(embed["items"].length).to eq(5)
        expect(embed["items"].map { |item| item["$type"] }).to all(eq("app.bsky.embed.gallery#image"))
        expect(embed["items"].first).to include("image", "alt", "aspectRatio")
      end

      it "makes the alt text no longer than the limit" do
        stub_photo_uploads

        service.post!(rkey: "3kabc", text: "Photos", photos: [ photo("a" * 2100) ])

        expect(@sent["record"]["embed"]["images"].first["alt"].length).to eq(described_class::MAX_ALT_GRAPHEMES)
      end

      # ⚠️ A post with three of its four photos is not the post that the owner wrote.
      it "raises and writes no record when one upload fails" do
        stub_photo_uploads(fail_at: 2)

        expect { service.post!(rkey: "3kabc", text: "Photos", photos: Array.new(3) { photo }) }
          .to raise_error(/upload a photo/)
        expect(@sent).to be_nil
      end

      it "refuses a card and photos together" do
        card = OpenGraph::Card.new(url: "https://example.test/post/", title: "A title",
                                   description: nil, image_url: nil)

        expect { service.post!(rkey: "3kabc", text: "Photos", card: card, photos: [ photo ]) }
          .to raise_error(ArgumentError)
      end

      it "refuses more photos than the most, with an error that no retry can correct" do
        expect { service.post!(rkey: "3kabc", text: "Photos", photos: Array.new(described_class::MAX_IMAGES + 1) { photo }) }
          .to raise_error(PermanentError, /at most/)
      end
    end

    describe "the website card" do
      let(:card) do
        OpenGraph::Card.new(url: "https://example.test/post/", title: "A title",
                            description: "A summary.", image_url: "https://cdn.test/og.png")
      end

      before do
        stub_streamed_get("https://cdn.test/og.png", body: "bytes", headers: { "content-type" => "image/png" })
        allow(HTTParty).to receive(:post)
          .with(a_string_including("com.atproto.repo.uploadBlob"), anything)
          .and_return(instance_double(HTTParty::Response, success?: true, code: 200,
                                      body: { blob: { "$type" => "blob" } }.to_json))
      end

      # Captures the blob that uploadBlob sent, so an example can read it.
      def stub_upload_blob
        uploaded = nil
        allow(HTTParty).to receive(:post)
          .with(a_string_including("com.atproto.repo.uploadBlob"), anything) do |_url, options|
            uploaded = options
            instance_double(HTTParty::Response, success?: true, code: 200,
                            body: { blob: { "$type" => "blob" } }.to_json)
          end
        -> { uploaded }
      end

      it "makes an app.bsky.embed.external with the thumbnail" do
        service.post!(rkey: "3kabc", text: "Read this", card: card)

        embed = @sent["record"]["embed"]
        expect(embed["$type"]).to eq("app.bsky.embed.external")
        expect(embed["external"]["uri"]).to eq("https://example.test/post/")
        expect(embed["external"]["title"]).to eq("A title")
        expect(embed["external"]["description"]).to eq("A summary.")
        expect(embed["external"]["thumb"]).to eq({ "$type" => "blob" })
      end

      describe "the standard.site refs" do
        let(:document_uri) { "at://did:plc:abc/site.standard.document/doc1" }
        let(:publication_uri) { "at://did:plc:abc/site.standard.publication/pub1" }
        let(:standard_card) do
          OpenGraph::Card.new(url: "https://example.test/post/", title: "A title",
                              description: "A summary.", image_url: nil,
                              document_uri: document_uri, publication_uri: publication_uri)
        end

        def stub_get_record(cids = { "doc1" => "bafydoc", "pub1" => "bafypub" })
          allow(HTTParty).to receive(:get)
            .with(a_string_including("com.atproto.repo.getRecord"), anything) do |_url, options|
              rkey = options[:query][:rkey]
              cid = cids[rkey]
              instance_double(HTTParty::Response, success?: cid.present?, code: cid ? 200 : 404,
                              body: { uri: "at://did:plc:abc/x/#{rkey}", cid: cid }.to_json,
                              request: nil)
            end
        end

        # ⚠️ This is what makes Bluesky render the standard.site card and not the ordinary one. The
        # embed stays an app.bsky.embed.external, and associatedRefs is what it adds.
        it "adds the document and the publication, in that order" do
          stub_get_record

          service.post!(rkey: "3kabc", text: "Read this", card: standard_card)

          refs = @sent["record"]["embed"]["external"]["associatedRefs"]
          expect(@sent["record"]["embed"]["$type"]).to eq("app.bsky.embed.external")
          expect(refs).to eq([
            { "uri" => "at://did:plc:abc/x/doc1", "cid" => "bafydoc" },
            { "uri" => "at://did:plc:abc/x/pub1", "cid" => "bafypub" }
          ])
        end

        # ⚠️ A strongRef needs the CID, and an at:// URI does not hold one. Thus the code must read
        # each record.
        it "reads each record from the PDS of the repo" do
          stub_get_record

          service.post!(rkey: "3kabc", text: "Read this", card: standard_card)

          expect(HTTParty).to have_received(:get).with(
            "https://pds.test/xrpc/com.atproto.repo.getRecord",
            hash_including(query: { repo: "did:plc:abc", collection: "site.standard.document",
                                    rkey: "doc1" })
          )
        end

        # A page on another site publishes no such tag. Bluesky then renders the ordinary card.
        it "adds no refs for a page with no standard.site tags" do
          service.post!(rkey: "3kabc", text: "Read this", card: card)

          expect(@sent["record"]["embed"]["external"]).not_to have_key("associatedRefs")
        end

        # ⚠️ It falls back with no message, on purpose: an ordinary card is still a good card.
        it "falls back to the ordinary card when the record cannot be read" do
          stub_get_record({})

          service.post!(rkey: "3kabc", text: "Read this", card: standard_card)

          expect(@sent["record"]["embed"]["external"]).not_to have_key("associatedRefs")
          expect(@sent["record"]["embed"]["external"]["uri"]).to eq("https://example.test/post/")
        end

        # ⚠️ The publication tag is on each page of a site, and the document is the thing that names
        # one article. Thus the publication alone is not a card.
        it "adds nothing when only the publication resolves" do
          stub_get_record({ "pub1" => "bafypub" })

          service.post!(rkey: "3kabc", text: "Read this", card: standard_card)

          expect(@sent["record"]["embed"]["external"]).not_to have_key("associatedRefs")
        end

        it "keeps the document alone when the publication cannot be read" do
          stub_get_record({ "doc1" => "bafydoc" })

          service.post!(rkey: "3kabc", text: "Read this", card: standard_card)

          expect(@sent["record"]["embed"]["external"]["associatedRefs"].size).to eq(1)
        end

        # ⚠️ A PDS answers getRecord for its own repos only, thus another DID needs its DID document
        # first. did:web gives nil here, and the card is then the ordinary one.
        it "makes no ref for a DID method that it cannot resolve" do
          card = OpenGraph::Card.new(url: "https://other.test/post/", title: "T", description: "D",
                                     image_url: nil,
                                     document_uri: "at://did:web:other.test/site.standard.document/d")

          service.post!(rkey: "3kabc", text: "Read this", card: card)

          expect(@sent["record"]["embed"]["external"]).not_to have_key("associatedRefs")
        end
      end

      # ⚠️ The link is the card, and it is not in the text. Thus the URL uses none of the 300
      # characters.
      it "keeps the URL out of the text" do
        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(@sent["record"]["text"]).to eq("Read this")
      end

      # A card with no picture still renders. Thus a failed image must never lose the post.
      it "still posts when the image fails" do
        stub_streamed_get("https://cdn.test/og.png", body: "", code: 500)

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
      end

      it "asks for the picture with its own user agent and a timeout" do
        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(HTTParty).to have_received(:get).with(
          "https://cdn.test/og.png",
          hash_including(headers: hash_including("User-Agent" => OpenGraph::USER_AGENT),
                         open_timeout: OpenGraph::OPEN_TIMEOUT, read_timeout: OpenGraph::READ_TIMEOUT)
        )
      end

      # ⚠️ The picture belongs to a page that the owner linked to, and the worker is a 512MB VM. A
      # picture past the download limit loses the thumbnail, and never the post.
      it "drops a picture past the download limit and still posts" do
        stub_streamed_get("https://cdn.test/og.png", body: "x" * (described_class::MAX_CARD_IMAGE_BYTES + 1),
                          headers: { "content-type" => "image/png" }, fragments: 4)
        uploaded = stub_upload_blob

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(uploaded.call).to be_nil
        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
      end

      # A 200 that is an HTML error page must not go up as a picture.
      it "drops a body that is not an image" do
        stub_streamed_get("https://cdn.test/og.png", body: "<html>Not found</html>",
                          headers: { "content-type" => "text/html" })
        uploaded = stub_upload_blob

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(uploaded.call).to be_nil
        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
      end

      # A host with no Content-Type still serves a true picture. The decode is the check.
      it "decodes a picture that comes with no content type" do
        stub_streamed_get("https://cdn.test/og.png", body: "bytes")
        allow(Vips::Image).to receive(:thumbnail_buffer).and_return(Vips::Image.black(100, 50))
        uploaded = stub_upload_blob

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(uploaded.call[:headers]["Content-Type"]).to eq("image/jpeg")
        expect(@sent["record"]["embed"]["external"]["thumb"]).to eq({ "$type" => "blob" })
      end

      # ⚠️ An SVG is a document that can hold a script, and the preview of the Social page
      # sends these bytes from the admin host. The decode makes it a JPEG.
      it "decodes an SVG and never sends it as it came" do
        stub_streamed_get("https://cdn.test/og.png", body: "<svg><script>alert(1)</script></svg>",
                          headers: { "content-type" => "image/svg+xml; charset=utf-8" })
        allow(Vips::Image).to receive(:thumbnail_buffer).and_return(Vips::Image.black(100, 50))

        picture = service.card_image("https://cdn.test/og.png")

        expect(picture[:content_type]).to eq("image/jpeg")
        expect(picture[:body]).not_to include("<script>")
      end

      it "gives no picture for an SVG that libvips cannot decode" do
        stub_streamed_get("https://cdn.test/og.png", body: "<svg><script>alert(1)</script></svg>",
                          headers: { "content-type" => "image/svg+xml" })
        allow(Vips::Image).to receive(:thumbnail_buffer).and_raise(Vips::Error, "not an image")

        expect(service.card_image("https://cdn.test/og.png")).to be_nil
      end

      it "keeps the type of a small picture in a format that a browser draws" do
        stub_streamed_get("https://cdn.test/og.png", body: "bytes", headers: { "content-type" => "IMAGE/PNG" })
        allow(Vips::Image).to receive(:thumbnail_buffer)

        picture = service.card_image("https://cdn.test/og.png")

        expect(picture).to eq({ body: "bytes", content_type: "image/png" })
        expect(Vips::Image).not_to have_received(:thumbnail_buffer)
      end

      # ⚠️ A blob past the limit fails at putRecord and takes the whole post with it. A picture
      # that stays too large after the shrink must go away, and the post must not.
      it "drops a picture that is still past the blob limit after the shrink" do
        stub_streamed_get("https://cdn.test/og.png", body: "x" * (described_class::MAX_BLOB_BYTES + 1),
                          headers: { "content-type" => "image/png" })
        # A plain double: ruby-vips makes `jpegsave_buffer` at run time, thus an instance_double
        # cannot see it.
        still_big = double("Vips::Image", width: 100, jpegsave_buffer: "j" * (described_class::MAX_BLOB_BYTES + 1))
        allow(Vips::Image).to receive(:thumbnail_buffer).and_return(still_big)
        uploaded = stub_upload_blob

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(uploaded.call).to be_nil
        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
      end

      # ⚠️ The card of a Short, or of a page on another site, has no og:image at all. The post must
      # still go out.
      it "posts a card with no picture" do
        bare = OpenGraph::Card.new(url: "https://example.test/short/", title: "A short",
                                   description: nil, image_url: nil)

        service.post!(rkey: "3kabc", text: "Read this", card: bare)

        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
        expect(@sent["record"]["embed"]["external"]["uri"]).to eq("https://example.test/short/")
      end

      # ⚠️ libvips is a native library, and the require is inside #shrink and not at the top of the
      # file. Thus a post with a picture that needs no shrink never needs libvips at all, and a
      # machine without it gets a card with no picture in place of a 500. LoadError is not a
      # StandardError, thus the rescue there names it.
      it "posts with no picture on a machine that has no libvips" do
        big = "x" * (described_class::MAX_BLOB_BYTES + 1)
        allow(HTTParty).to receive(:get)
          .with("https://cdn.test/og.png", anything)
          .and_return(instance_double(HTTParty::Response, success?: true, body: big, code: 200,
                                      headers: { "content-type" => "image/png" }))
        allow_any_instance_of(described_class).to receive(:require).with("vips")
          .and_raise(LoadError, "cannot load such file -- vips")

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(@sent["record"]["embed"]["external"]).not_to have_key("thumb")
        expect(@sent["record"]["text"]).to eq("Read this")
      end

      # ⚠️ A blob past the limit fails at putRecord and not at the upload, thus the whole post
      # would go away and the message would name the embed.
      it "shrinks a picture that is over the blob limit" do
        stub_streamed_get("https://cdn.test/og.png", body: "x" * (described_class::MAX_BLOB_BYTES + 1),
                          headers: { "content-type" => "image/png" })
        # A true image, thus the JPEG encode really runs. The download is the only stub: the body
        # stands for a file that is too large, and libvips never decodes it. The shrink is at the
        # decode, thus the stub answers with the small picture that thumbnail_buffer would give.
        allow(Vips::Image).to receive(:thumbnail_buffer)
          .with(anything, AtProto::SHRINK_STEPS.first[:width], size: :down)
          .and_return(Vips::Image.black(AtProto::SHRINK_STEPS.first[:width], 600))
        uploaded = stub_upload_blob

        service.post!(rkey: "3kabc", text: "Read this", card: card)

        expect(uploaded.call[:body].bytesize).to be < described_class::MAX_BLOB_BYTES
        expect(uploaded.call[:headers]["Content-Type"]).to eq("image/jpeg")
        expect(@sent["record"]["embed"]["external"]["thumb"]).to eq({ "$type" => "blob" })
      end
    end

    describe "the facets" do
      it "marks a bare URL" do
        service.post!(rkey: "3kabc", text: "See https://example.test/x for more")

        facet = @sent["record"]["facets"].first
        expect(facet["features"].first["$type"]).to eq("app.bsky.richtext.facet#link")
        expect(facet["features"].first["uri"]).to eq("https://example.test/x")
        expect(facet["index"]).to eq({ "byteStart" => 4, "byteEnd" => 26 })
      end

      it "marks a hashtag without its #" do
        service.post!(rkey: "3kabc", text: "Done #ironman")

        facet = @sent["record"]["facets"].first
        expect(facet["features"].first).to eq({ "$type" => "app.bsky.richtext.facet#tag", "tag" => "ironman" })
      end

      it "resolves a mention to a DID" do
        allow(HTTParty).to receive(:get)
          .with(a_string_including("resolveHandle"), anything)
          .and_return(instance_double(HTTParty::Response, success?: true,
                                      body: { did: "did:plc:xyz" }.to_json))

        service.post!(rkey: "3kabc", text: "Hi @friend.bsky.social")

        facet = @sent["record"]["facets"].first
        expect(facet["features"].first).to eq({ "$type" => "app.bsky.richtext.facet#mention", "did" => "did:plc:xyz" })
      end

      # ⚠️ A mention facet with no DID makes the record invalid, thus the code drops it.
      it "drops a mention that the PDS cannot resolve" do
        allow(HTTParty).to receive(:get)
          .with(a_string_including("resolveHandle"), anything)
          .and_return(instance_double(HTTParty::Response, success?: false, code: 400, body: ""))

        service.post!(rkey: "3kabc", text: "Hi @nobody.bsky.social")

        expect(@sent["record"]["facets"]).to be_nil
      end

      # ⚠️ The offsets are in bytes of the UTF-8 text, and not in characters. An accented letter is
      # 1 character and 2 bytes, thus a character offset would move each highlight after it.
      it "counts the offsets in bytes" do
        service.post!(rkey: "3kabc", text: "café https://example.test/x")

        expect(@sent["record"]["facets"].first["index"]["byteStart"]).to eq(6)
      end

      it "sends no facets for plain words" do
        service.post!(rkey: "3kabc", text: "Just some words")

        expect(@sent["record"]).not_to have_key("facets")
      end

      # ⚠️ Two facets over one range render as a broken link. A mention inside a URL is part of
      # the URL, and the PDS never hears about it.
      it "leaves a mention inside a link alone" do
        allow(HTTParty).to receive(:get).with(a_string_including("resolveHandle"), anything)

        service.post!(rkey: "3kabc", text: "See https://bsky.app/profile/@me.bsky.social now")

        types = @sent["record"]["facets"].map { |facet| facet["features"].first["$type"] }
        expect(types).to eq([ "app.bsky.richtext.facet#link" ])
        expect(HTTParty).not_to have_received(:get).with(a_string_including("resolveHandle"), anything)
      end

      it "leaves a tag inside a link alone" do
        service.post!(rkey: "3kabc", text: "See https://example.test/#results and #ironman")

        tags = @sent["record"]["facets"].filter_map { |facet| facet["features"].first["tag"] }
        expect(tags).to eq([ "ironman" ])
      end

      # The client of Bluesky does not count "#1" as a tag either.
      it "does not mark a number as a tag" do
        service.post!(rkey: "3kabc", text: "Finished #1 in my age group")

        expect(@sent["record"]).not_to have_key("facets")
      end

      # ⚠️ A pattern of `\S+` swept up the quotation mark that closes, and the facet then named an
      # address that does not exist.
      it "gives up a quotation mark that closes around an address" do
        service.post!(rkey: "3kabc", text: %(Read "https://example.test/a" now))

        expect(@sent["record"]["facets"].first["features"].first["uri"]).to eq("https://example.test/a")
      end

      # ⚠️ The bare address continues into the words of the link. Two link facets over one range
      # make a client render a broken link.
      it "makes one facet when a bare address runs into the words of a link" do
        service.post!(rkey: "3kabc", text: "https://example.test/[docs](https://b.example/x)")
        facets = @sent["record"]["facets"]

        ranges = facets.map { |f| f["index"]["byteStart"]...f["index"]["byteEnd"] }
        ranges.combination(2) do |a, b|
          expect(a.begin < b.end && b.begin < a.end).to be(false)
        end
      end

      # ⚠️ A list of the permitted characters cut this back to "https://example.test/", which is a
      # link to the WRONG page and not a short one.
      it "keeps a path that is not ASCII" do
        service.post!(rkey: "3kabc", text: "Read https://example.test/日本 today")

        expect(@sent["record"]["facets"].first["features"].first["uri"])
          .to eq("https://example.test/日本")
      end

      # ⚠️ The pattern took no closing bracket before, thus this link got a facet over
      # "…/Kona_(Hawaii" alone, which goes nowhere.
      it "keeps the closing bracket of an address that holds an opening one" do
        service.post!(rkey: "3kabc", text: "Read https://en.wikipedia.org/wiki/Kona_(Hawaii) today")

        expect(@sent["record"]["facets"].first["features"].first["uri"])
          .to eq("https://en.wikipedia.org/wiki/Kona_(Hawaii)")
      end

      # ⚠️ And the other direction: the bracket that closes an aside is not part of the address.
      it "gives up a closing bracket when the address holds no opening one" do
        service.post!(rkey: "3kabc", text: "An aside (see https://example.test/a) and more")
        facet = @sent["record"]["facets"].first

        expect(facet["features"].first["uri"]).to eq("https://example.test/a")
        expect(@sent["record"]["text"].byteslice(
          facet["index"]["byteStart"], facet["index"]["byteEnd"] - facet["index"]["byteStart"]
        )).to eq("https://example.test/a")
      end

      # ⚠️ Ruby reads `\w` as ASCII, thus this gave the tag "caf" and a facet over one part of a
      # word.
      it "marks a tag that holds a character which is not ASCII" do
        service.post!(rkey: "3kabc", text: "Morning #café run")

        expect(@sent["record"]["facets"].first["features"].first["tag"]).to eq("café")
      end

      it "keeps a hyphen inside a tag" do
        service.post!(rkey: "3kabc", text: "A #trail-run today")

        expect(@sent["record"]["facets"].first["features"].first["tag"]).to eq("trail-run")
      end

      # ⚠️ The client removes the punctuation at the end, thus the facet must become shorter too or
      # it covers a character that the tag does not hold.
      it "removes the punctuation at the end of a tag" do
        service.post!(rkey: "3kabc", text: "Done #ironman!")
        facet = @sent["record"]["facets"].first
        text = @sent["record"]["text"]

        expect(facet["features"].first["tag"]).to eq("ironman")
        expect(text.byteslice(facet["index"]["byteStart"],
                              facet["index"]["byteEnd"] - facet["index"]["byteStart"])).to eq("#ironman")
      end

      # ⚠️ A tag past the limit makes the full record invalid, thus it would take the post with it.
      it "drops a tag that is longer than the limit" do
        service.post!(rkey: "3kabc", text: "Hello ##{'a' * (described_class::MAX_TAG_GRAPHEMES + 1)}")

        expect(@sent["record"]).not_to have_key("facets")
      end

      # ⚠️ In order of the byte offset, as the client of Bluesky writes them.
      it "puts the facets in order of where they start" do
        service.post!(rkey: "3kabc", text: "#early then [a link](https://example.test/a) after")

        starts = @sent["record"]["facets"].map { |facet| facet["index"]["byteStart"] }
        expect(starts).to eq(starts.sort)
      end

      # ⚠️ The record holds the PLAIN words and the address is in the facet. Thus the URL uses none
      # of the 300 characters, and that is the whole point of a Markdown link here.
      describe "a Markdown link" do
        it "writes the words in the record and the address in the facet" do
          service.post!(rkey: "3kabc", text: "Read [my post](https://example.test/a) today")

          expect(@sent["record"]["text"]).to eq("Read my post today")
          facet = @sent["record"]["facets"].first
          expect(facet["features"].first)
            .to eq({ "$type" => "app.bsky.richtext.facet#link", "uri" => "https://example.test/a" })
          expect(facet["index"]).to eq({ "byteStart" => 5, "byteEnd" => 12 })
        end

        it "takes the definition line of a reference out of the record" do
          service.post!(rkey: "3kabc", text: "Read [my post][a] today\n\n[a]: https://example.test/a")

          expect(@sent["record"]["text"]).to eq("Read my post today")
          expect(@sent["record"]["facets"].first["features"].first["uri"])
            .to eq("https://example.test/a")
        end

        # ⚠️ The offsets come from the PLAIN text, thus an accented letter before a link moves it.
        it "counts the offsets in bytes of the plain text" do
          service.post!(rkey: "3kabc", text: "café [ünïcode](https://example.test/a)")

          expect(@sent["record"]["text"]).to eq("café ünïcode")
          expect(@sent["record"]["facets"].first["index"]).to eq({ "byteStart" => 6, "byteEnd" => 15 })
        end

        # ⚠️ Two facets over one range render as a broken link, and the words of a link can hold an
        # address of their own.
        it "does not mark a bare URL inside the words of a link a second time" do
          service.post!(rkey: "3kabc", text: "[https://a.test](https://b.test)")

          uris = @sent["record"]["facets"].map { |facet| facet["features"].first["uri"] }
          expect(uris).to eq([ "https://b.test" ])
        end

        it "gives two links with the same words their own facet" do
          service.post!(rkey: "3kabc", text: "[one](https://a.test) and [one](https://b.test)")

          expect(@sent["record"]["text"]).to eq("one and one")
          expect(@sent["record"]["facets"].map { |facet| facet["index"] })
            .to eq([ { "byteStart" => 0, "byteEnd" => 3 }, { "byteStart" => 8, "byteEnd" => 11 } ])
        end

        it "leaves words that are not a link exactly as they are" do
          service.post!(rkey: "3kabc", text: "I ate [a lot](really) today")

          expect(@sent["record"]["text"]).to eq("I ate [a lot](really) today")
          expect(@sent["record"]).not_to have_key("facets")
        end
      end
    end

    it "raises when the PDS refuses the write, thus the job runs again" do
      allow(HTTParty).to receive(:post)
        .with(a_string_including("com.atproto.repo.putRecord"), anything)
        .and_return(instance_double(HTTParty::Response, success?: false, code: 400, body: "bad"))

      expect { service.post!(rkey: "3kabc", text: "Hi") }.to raise_error(/refused/)
    end
  end

  # ⚠️ This method exists because #resolve_handle cannot tell "the PDS does not know that handle"
  # from "the PDS did not answer". The Social page refuses a draft on the first, and it must
  # never refuse one on the second.
  describe "#handle_missing?" do
    def stub_resolve(**answer)
      allow(HTTParty).to receive(:get)
        .with(a_string_including("resolveHandle"), anything)
        .and_return(instance_double(HTTParty::Response, **answer))
    end

    it "is true for the definite refusal of the PDS" do
      stub_resolve(code: 400)

      expect(service.handle_missing?("nobody.bsky.social")).to be true
    end

    it "is false when the PDS knows the handle" do
      stub_resolve(code: 200)

      expect(service.handle_missing?("friend.bsky.social")).to be false
    end

    # Each example below is an outage of the PDS, and the draft must still go out: the other two
    # networks do not need Bluesky to work.
    it "is false when the PDS answers with a fault" do
      stub_resolve(code: 500)

      expect(service.handle_missing?("friend.bsky.social")).to be false
    end

    it "is false when the call times out" do
      allow(HTTParty).to receive(:get)
        .with(a_string_including("resolveHandle"), anything)
        .and_raise(Net::OpenTimeout)

      expect(service.handle_missing?("friend.bsky.social")).to be false
    end

    it "is false for a blank handle, and it asks the PDS nothing" do
      allow(HTTParty).to receive(:get)

      expect(service.handle_missing?("")).to be false
      expect(HTTParty).not_to have_received(:get)
    end

    # ⚠️ The action calls this more than one time inside a 20-second rack-timeout request.
    it "gives the call a timeout" do
      stub_resolve(code: 200)

      service.handle_missing?("friend.bsky.social")

      expect(HTTParty).to have_received(:get)
        .with(a_string_including("resolveHandle"),
              hash_including(timeout: Bluesky::RESOLVE_TIMEOUT))
    end
  end
end
