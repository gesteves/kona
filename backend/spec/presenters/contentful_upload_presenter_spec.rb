require "rails_helper"

RSpec.describe ContentfulUploadPresenter do
  before { stub_env("TIME_ZONE" => "America/Denver") }

  def present(staged: false, **overrides)
    described_class.new({
      "id" => "a" * 32, "title" => "IMG_4821", "file_name" => "IMG_4821.jpg",
      "status" => "processing", "asset_id" => nil, "error" => nil,
      "uploaded_at" => "2026-09-22T12:00:00Z"
    }.merge(overrides), staged: staged, today: Date.new(2026, 9, 22))
  end

  it "reads the record" do
    expect(present).to have_attributes(id: "a" * 32, title: "IMG_4821", thumbnail?: false)
    expect(present("thumbnail" => true)).to be_thumbnail
  end

  it "answers each state, one at a time" do
    expect(present).to be_processing
    expect(present("status" => "published")).not_to be_processing
    expect(present("status" => "failed")).to be_failed
  end

  # A record from a version before a new status, or one that a person edited, must still render.
  it "reads a status that it does not know as processing" do
    expect(present("status" => "sideways").status).to eq("processing")
    expect(present("status" => nil).status).to eq("processing")
  end

  it "says what the file does now, or when it was published" do
    expect(present.details).to eq(I18n.t("admin.contentful_uploads.index.publishing"))
    expect(present("status" => "failed", "error" => "Too large.").details).to eq("Too large.")
    expect(present("status" => "failed", "error" => "").details).to eq(I18n.t("admin.contentful_uploads.index.failed"))
    expect(present("status" => "published", "published_at" => "2026-09-22T18:05:00Z").details)
      .to eq(I18n.t("admin.contentful_uploads.index.added", day: I18n.t("admin.days.today"), time: "12:05 PM"))
  end

  # The job needs the staged file or the asset. With none of the two, it can only leave the list.
  it "can run a failed file again only when the job still has something to publish" do
    expect(present("status" => "failed").retryable?).to be(false)
    expect(present("status" => "failed", staged: true).retryable?).to be(true)
    expect(present("status" => "failed", "asset_id" => "asset-1").retryable?).to be(true)
    expect(present("status" => "published", "asset_id" => "asset-1").retryable?).to be(false)
  end

  describe described_class::File do
    # ⚠️ Each member has a blank default, because the partial writes each one into an attribute of
    # a form control.
    it "defaults each member to an empty string" do
      file = described_class.new

      expect(file.id).to eq("")
      expect(file.title).to eq("")
      expect(file.alt).to eq("")
    end

    it "keeps the values that it gets, as strings" do
      file = described_class.new(id: "b" * 32, title: :name, alt: "Words")

      expect(file.id).to eq("b" * 32)
      expect(file.title).to eq("name")
      expect(file.alt).to eq("Words")
    end
  end
end
