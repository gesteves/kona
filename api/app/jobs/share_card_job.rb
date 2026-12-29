# Gets the data of one share card, and lets Claude write the workout summary the first time. It runs
# outside the request because the streams, the calendars, and that call can take more than 20 seconds.
#
# ⚠️ It has no retry: the owner looks at a spinner, thus a failure must show at once. The page has a
# "Try again" button.
class ShareCardJob < ApplicationJob
  # @param id [String] The Intervals.icu activity id.
  def perform(id)
    store = ShareCardStore.new
    data = ShareCardData.new.build(id)
    summary = store.summary(id) || write_summary(store, id, data["planned"])
    store.ready(id, summary ? data.merge("subtitle" => summary) : data)
  rescue ShareCardData::Unsupported => e
    Rails.logger.info("Share card: #{e.message}")
    store.failed(id, "unsupported")
  rescue StandardError => e
    Rails.logger.error("Share card: no data for activity #{id} (#{e.class}: #{e.message})")
    ErrorReporter.report_upstream(e, service: "ShareCard", context: "share card data")
    store.failed(id, e.is_a?(ApplicationService::HttpError) && e.status == 404 ? "not_found" : "unavailable")
  end

  private

  # @return [String, nil] Nil with no planned workout, and when the call fails. The card then keeps its
  #   other subtitle.
  def write_summary(store, id, planned)
    summary = ActivityDescription::Llm.planned_summary(planned)
    store.save_summary(id, summary) if summary
    summary
  rescue StandardError => e
    ErrorReporter.report_upstream(e, service: "ShareCard", context: "share card summary")
    nil
  end
end
