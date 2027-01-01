# Gets the data of one course map. It runs outside the request because the streams can take many seconds.
#
# ⚠️ It has no retry: the owner looks at a spinner, thus a failure must show at once. The page has a
# "Try again" button.
class CourseMapJob < ApplicationJob
  # @param id [String] The Intervals.icu activity id.
  def perform(id)
    store = CourseMapStore.new
    store.ready(id, CourseMapData.new.build(id))
  rescue ShareCardData::Unsupported => e
    Rails.logger.info("Course map: #{e.message}")
    store.failed(id, "unsupported")
  rescue StandardError => e
    Rails.logger.error("Course map: no data for activity #{id} (#{e.class}: #{e.message})")
    ErrorReporter.report_upstream(e, service: "CourseMap", context: "course map data")
    store.failed(id, e.is_a?(ApplicationService::HttpError) && e.status == 404 ? "not_found" : "unavailable")
  end
end
