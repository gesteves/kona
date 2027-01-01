# Renders one course map into Redis, for the request that waits for it. Refer to
# Admin::CourseMapsController#wait_for_image.
#
# ⚠️ It has no retry: after some seconds, no request waits for the image.
class CourseMapRenderJob < ApplicationJob
  # @param id [String] The Intervals.icu activity id.
  # @param shape [String] A key of CourseMapRenderer::SHAPES.
  # @param settings [Hash] The values of the form.
  # @param image_key [String] From CourseMapStore#image_key.
  # @param slot [String] The name that the request gave to CourseMapStore#want_image.
  # @param part [String] "preview", "layer", or "export": a method of CourseMapRenderer.
  def perform(id, shape, settings, image_key, slot, part)
    store = CourseMapStore.new
    RENDER_LOCK.synchronize do
      next if store.image(image_key).is_a?(String)
      next unless store.image_wanted?(id, slot, image_key)

      data = store.data(id)
      next store.fail_image(image_key) if data.nil?

      image = render(CourseMapRenderer.new(data: data, settings: CourseMapSettings.new(settings), shape: shape), part)
      ttl = part == "export" ? CourseMapStore::EXPORT_TTL : CourseMapStore::IMAGE_TTL
      image ? store.save_image(image_key, image, ttl: ttl) : store.fail_image(image_key)
      # ⚠️ Ruby does not see the memory of libvips. Refer to ShareCardRenderJob.
      GC.start
    end
  rescue StandardError => e
    Rails.logger.error("Course map: could not render #{id} (#{e.class}: #{e.message})")
    ErrorReporter.report_upstream(e, service: "CourseMap", context: "course map render")
    store.fail_image(image_key)
  end

  private

  # @return [String, nil] The bytes of the image.
  def render(map, part)
    case part
    when "preview" then map.preview
    when "layer" then map.layer
    when "export" then map.export
    end
  end
end
