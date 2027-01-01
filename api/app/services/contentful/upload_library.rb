require "time"

# The record of each file that the media uploader sent to Contentful, and what became of it. It
# makes no network call, thus it is not an ApplicationService.
#
# The page cannot say "it worked" at the submit: `ContentfulAssetJob` does the work, and the
# processing of a file at Contentful is asynchronous. Thus the job writes its result here and the
# page reads it again each few seconds, as the Maps page does with its tilesets.
#
# ⚠️ This is a short history and not a durable record. The asset itself is in Contentful, thus
# nothing here is the only copy of anything, and `#stage` prunes.
class UploadLibrary
  include JsonRecordLibrary

  # The Redis hash: the field is the id of the staged file, and the value is the JSON record.
  REDIS_KEY = "contentful:uploads".freeze

  # ⚠️ "processing" is the word that `job_status_controller.js` compares against. Do not change it
  # in one place only.
  STATUSES = %w[processing published failed].freeze

  # The most records that stay, and how long one stays.
  MAX_ENTRIES = 50
  MAX_AGE = 7.days

  # Records one file at the submit, before the job runs.
  #
  # ⚠️ A record that already has an asset id keeps it. `ContentfulAssetJob` makes an asset only
  # when the id is absent, thus a submit that removed the id would leave a duplicate in the space.
  # @param id [String] The id of the staged file. It is also the id of this record.
  # @param title [String] `fields.title` of the asset.
  # @param alt [String] `fields.description` of the asset.
  # @param file_name [String] The name of the file that the owner picked.
  # @param thumbnail [Boolean] True when UploadThumbnail has the picture of the file.
  # @return [String] The id.
  def stage(id:, title:, alt:, file_name:, thumbnail: false)
    write(id, {
      "id" => id,
      "title" => title.to_s,
      "alt" => alt.to_s,
      "file_name" => file_name.to_s,
      "thumbnail" => thumbnail,
      "status" => "processing",
      "asset_id" => find(id)&.dig("asset_id"),
      "error" => nil,
      "uploaded_at" => Time.now.utc.iso8601
    })
    prune
    id
  end

  private

  # Removes each record past MAX_AGE, and then the oldest above MAX_ENTRIES. Both limits apply
  # here, and not on the Maps page, because a record here is a receipt and not a thing that the
  # owner opens again.
  def prune
    cutoff = MAX_AGE.ago
    records.prune(
      max: MAX_ENTRIES,
      sort_by: ->(record) { record["uploaded_at"].to_s },
      keep: ->(record) { fresh?(record, cutoff) }
    )
  end

  # A record with no date, or with one that Ruby cannot read, is not fresh: it goes away.
  def fresh?(record, cutoff)
    Time.parse(record["uploaded_at"].to_s) >= cutoff
  rescue ArgumentError, TypeError
    false
  end
end
