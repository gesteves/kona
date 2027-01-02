# Posts one post of a draft from the Social page to Threads, then adds the job of the next
# one. Refer to SocialPostJob for the one-job-for-each-post rule and the enqueue lock.
#
# ⚠️ You can do each attempt more than one time. Meta gives no idempotency header, thus
# `Threads#post!` keeps the id of the media container in Redis below `key`. A retry then publishes
# the container that it made already, in place of a second one.
class ThreadsPostJob < SocialPostJob
  # The prefix of each lock key. ⚠️ Threads has no idempotency on its side, thus this lock is the
  # one thing that stops a second post below a key.
  ENQUEUE_LOCK_PREFIX = "threads:thread:".freeze

  # @param posts [Array<Hash>] `[{ "key" =>, "text" =>, "link" =>, "photos" => }, …]`, the whole
  #   thread. ⚠️ Each holds the same `"topic"`, when the owner gave one. `photos` is
  #   `[{ "id" =>, "alt" => }, …]` and it is absent from a post with none.
  #   Each setting is absent for its default. Refer to SocialSettings#payload.
  # @param index [Integer] Which post of that list this job writes.
  # @param reply_to_id [String, nil] The media id of the post above, or nil for the first.
  def perform(posts, index = 0, reply_to_id = nil)
    post = posts[index]
    return if post.blank?

    # ⚠️ It logs BEFORE the request. A failure raises, thus without this line the report
    # names no post of the thread and a thread of five gives five reports that read alike.
    Rails.logger.info("ThreadsPostJob: posting #{index + 1}/#{posts.length}")

    # ⚠️ Meta GETs each photo from its URL, thus this reads no bytes.
    photos = photo_refs(post, index, posts.length).map do |photo|
      { url: SocialPhotos.public_url(photo[:id]), alt: photo[:alt] }
    end

    # ⚠️ Threads attaches the link itself, thus this reads no og: tags either.
    posted = Threads.new.post!(text: post["text"], url: post["link"],
                               idempotency_key: post["key"], reply_to_id: reply_to_id,
                               topic: post["topic"], photos: photos,
                               reply_control: post["reply_control"],
                               review_replies: post.fetch("review_replies", false),
                               share_to_instagram: post.fetch("share_to_instagram", false))
    Rails.logger.info("ThreadsPostJob: posted #{index + 1}/#{posts.length} as #{posted}")

    # ⚠️ It adds the next post at once. A `500` on a reply container does not mean that Meta needs
    # time for the parent, and a delay here changes nothing: refer to `Threads#make_container`. Do
    # not add a wait here without evidence for it.
    enqueue_next(posts, index + 1, posted)
  end
end
