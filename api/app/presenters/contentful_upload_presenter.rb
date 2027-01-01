# Presents one record of the media uploader, as a row of the "Added this week" list.
class ContentfulUploadPresenter
  include DayName

  attr_reader :id, :title

  # One tile of the form, before the owner submits it. The `<template>` of the page renders an
  # empty one, thus the tile markup is in the partial and in no other place.
  #
  # ⚠️ Each member has a blank default, and not nil: the partial writes each value into an
  # attribute of a form control.
  File = Data.define(:id, :title, :alt) do
    def initialize(id: "", title: "", alt: "")
      super(id: id.to_s, title: title.to_s, alt: alt.to_s)
    end
  end

  # @param record [Hash] One UploadLibrary record.
  # @param staged [Boolean] True when the staged file of the record still exists.
  # @param today [Date] Today, in the timezone of the page.
  def initialize(record, staged:, today:)
    @id = record["id"].to_s
    @title = record["title"].to_s
    @status = record["status"].to_s
    @thumbnail = record["thumbnail"]
    @error = record["error"].presence
    @retryable = record["asset_id"].present? || staged
    @at = (record["published_at"].presence || record["uploaded_at"]).to_s
    @today = today
  end

  # @return [String] "processing", "published", or "failed".
  def status
    UploadLibrary::STATUSES.include?(@status) ? @status : "processing"
  end

  # @return [Boolean] True while the job still makes the asset.
  def processing? = status == "processing"

  # @return [Boolean] True when the publish stopped after the last attempt.
  def failed? = status == "failed"

  # @return [Boolean] True when the job can run again.
  def retryable? = failed? && @retryable

  # @return [Boolean] True when the list has a picture of the file.
  def thumbnail? = @thumbnail.present?

  # @return [String, nil] The line below the title: the state of the file, or the time that it was published.
  def details
    return I18n.t("admin.contentful_uploads.index.publishing") if processing?
    return @error || I18n.t("admin.contentful_uploads.index.failed") if failed?

    time = Time.iso8601(@at).in_time_zone(TimeZoneResolver.default)
    I18n.t("admin.contentful_uploads.index.added", day: day_name(time.to_date, today: @today), time: time.strftime("%-I:%M %p"))
  rescue ArgumentError
    nil
  end
end
