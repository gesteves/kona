# Renders the map of one activity into Redis, for the request that waits for it. Refer to
# Admin::ShareCardsController#thumbnail.
#
# ⚠️ It has no retry: after some seconds, no request waits for the image.
class ActivityMapJob < ApplicationJob
  # @param id [String] The Intervals.icu activity id.
  def perform(id)
    store = ShareCardStore.new
    RENDER_LOCK.synchronize do
      next if store.thumbnail(id)

      image = ActivityMap.new.render(id)
      image ? store.save_thumbnail(id, image) : store.fail_thumbnail(id)
      # ⚠️ Ruby does not see the memory of libvips. Refer to ShareCardRenderJob.
      GC.start
    end
  rescue StandardError => e
    Rails.logger.error("Activity map: could not render #{id} (#{e.class}: #{e.message})")
    ErrorReporter.report_upstream(e, service: "ShareCard", context: "activity map")
    store.fail_thumbnail(id)
  end
end
