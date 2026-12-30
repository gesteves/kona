# Posts one photo of the Social media page to the Instagram story, then adds the job of the next one.
# Refer to SocialPostJob for the one-job-for-each-post rule and the enqueue lock.
#
# ⚠️ You can do each attempt more than one time, because Instagram#post_story! keeps its progress below
# the key of the story.
class InstagramStoriesPostJob < SocialPostJob
  ENQUEUE_LOCK_PREFIX = "instagram:stories:".freeze

  # A story lasts for a day, thus one that is hours late is worse than none.
  # ⚠️ This must stay shorter than SocialPhotos::DRAFT_TTL and Instagram::STATE_TTL.
  sidekiq_options retry_for: 6.hours

  # @param stories [Array<Hash>] `[{ "key" =>, "photo" =>, "zoom" =>, "x" =>, "y" => }, …]`, in order.
  # @param index [Integer] The story of that list that this job posts.
  def perform(stories, index = 0)
    story = stories[index]
    return if story.blank?

    image = render(story, index, stories.length)
    Instagram.new.post_story!(image_url: SocialPhotos.public_url(image), idempotency_key: story["key"])
    Rails.logger.info("InstagramStoriesPostJob: posted #{index + 1}/#{stories.length}")

    enqueue_next(stories, index + 1)
  end

  private

  # @return [String] The id in SocialPhotos of the 9:16 image. Meta GETs it from its public URL.
  # @raise [PermanentError] When the photo is gone.
  def render(story, index, count)
    store = SocialPhotos.new
    photo = store.fetch(story["photo"].to_s)
    raise lost_photo({ "id" => story["photo"] }, index, count) if photo.nil?

    image = RENDER_LOCK.synchronize do
      StoryImage.render(photo[:image], zoom: story["zoom"], x: story["x"], y: story["y"])
    ensure
      # ⚠️ Ruby does not see the memory of libvips. Refer to ShareCardRenderJob.
      GC.start
    end
    store.store(image: image, width: StoryImage::WIDTH, height: StoryImage::HEIGHT)
  end
end
