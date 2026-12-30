# Renders one share card into Redis, for the request that waits for it. Refer to
# Admin::ShareCardsController#preview.
#
# ⚠️ It has no retry: after some seconds, no request waits for the image.
class ShareCardRenderJob < ApplicationJob
  # ⚠️ One render at a time. A render adds as much as 180MB for a moment, and the worker is a 512MB VM
  # that runs five jobs at the same time.
  LOCK = Mutex.new

  # @param id [String] The Intervals.icu activity id.
  # @param format [String] A key of ShareCardRenderer::FORMATS.
  # @param settings [Hash] The values of the form.
  # @param image_key [String] From ShareCardStore#image_key.
  # @param slot [String] The name that the request gave to ShareCardStore#want_image.
  # @param part [String] "card", or "map" for ShareCardRenderer#render_map.
  def perform(id, format, settings, image_key, slot = format, part = "card")
    store = ShareCardStore.new
    LOCK.synchronize do
      next if store.image(image_key).is_a?(String)
      next unless store.image_wanted?(id, slot, image_key)

      data = store.data(id)
      next store.fail_image(image_key) if data.nil?

      card = ShareCardRenderer.new(data: data, settings: ShareCardSettings.new(data, settings), format: format)
      image = part == "map" ? card.render_map : card.render
      image ? store.save_image(image_key, image) : store.fail_image(image_key)
      # ⚠️ Ruby does not see the memory of libvips, thus it keeps the images of many renders if this
      # does not ask for a collection.
      GC.start
    end
  rescue StandardError => e
    Rails.logger.error("Share card: could not render #{id} (#{e.class}: #{e.message})")
    ErrorReporter.report_upstream(e, service: "ShareCard", context: "share card render")
    store.fail_image(image_key)
  end
end
