# Refuses a request body that is larger than the path permits, before any code reads it. Puma
# buffers a large body to the disk, but `request.raw_post` and the form parser then read it into
# memory, on a 512MB machine with three threads. The webhook path reads the full body two times
# before any check of its signature.
#
# It reads CONTENT_LENGTH only. Puma reads a chunked body to its end and sets that header, thus
# no body reaches this code with no length.
#
# ⚠️ It applies to each method, and not to POST only. Puma reads the body of each method, the form
# parser reads it for each method, and the `*unmatched` catch-all takes each method.
class RequestBodyLimit
  # ⚠️ Plain integers: this file loads before ActiveSupport adds `megabytes` to Integer.
  MEGABYTE = 1024 * 1024
  # The most bytes for each path prefix. The first match wins. The course-map upload permits
  # MAX_FILES GPX files of MAX_BYTES in total, and the other paths take a form or a small JSON.
  # ⚠️ `/social/photos` is above `/social`, because the first match wins. A photo upload is one
  # file of as much as `PictureUpload::MAX_BYTES`, which is 50MB, and the draft is a small form.
  # This number is above that limit for the envelope of the multipart body.
  LIMITS = [
    [ "/course-maps", 32 * MEGABYTE ],
    [ "/social/photos", 64 * MEGABYTE ],
    # ⚠️ `/contentful/uploads/files` is above `/contentful` for the same reason: one picked file is
    # as much as `PictureUpload::MAX_BYTES`, and the page itself is a small form of ids and text.
    [ "/contentful/uploads/files", 64 * MEGABYTE ],
    [ "/contentful", MEGABYTE / 4 ],
    [ "/api/icons", MEGABYTE / 4 ],
    [ "/social", MEGABYTE / 4 ],
    [ "/webhooks/", MEGABYTE ]
  ].freeze
  DEFAULT_LIMIT = 64 * 1024
  # The largest limit of all the paths. config/puma.rb gives it to Puma, which then stops a larger
  # body before it writes that body to the disk.
  MAX_LIMIT = LIMITS.map(&:last).max

  def initialize(app)
    @app = app
  end

  def call(env)
    length = env["CONTENT_LENGTH"].to_i
    return @app.call(env) if length <= limit_for(env["PATH_INFO"].to_s)

    [ 413, { "content-type" => "text/plain; charset=utf-8" }, [ "413 Content Too Large\n" ] ]
  end

  # @return [Integer] The most bytes that the path permits.
  def limit_for(path)
    LIMITS.find { |prefix, _limit| path.start_with?(prefix) }&.last || DEFAULT_LIMIT
  end
end
