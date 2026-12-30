# Posts one share card to the Instagram story.
#
# ⚠️ You can do each attempt more than one time, because Instagram#post_story! keeps its progress below
# `key`.
class InstagramStoryJob < ApplicationJob
  # A story lasts for a day, thus one that is hours late is worse than none.
  # ⚠️ This must stay shorter than SocialPhotos::DRAFT_TTL and Instagram::STATE_TTL.
  sidekiq_options retry_for: 6.hours

  # @param photo_id [String] The id of the image in SocialPhotos. Meta GETs it from its public URL.
  # @param key [String] A value that is different for each story.
  def perform(photo_id, key)
    raise PermanentError, "InstagramStoryJob: the image #{photo_id} is gone" unless SocialPhotos.new.exists?(photo_id)

    Instagram.new.post_story!(image_url: SocialPhotos.public_url(photo_id), idempotency_key: key)
    Rails.logger.info("InstagramStoryJob: posted #{photo_id}")
  end
end
