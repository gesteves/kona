module Admin
  # The Story form of the Social media page: it adds a job that posts each photo to the Instagram story.
  # The parent renders the page.
  class SocialStoriesController < SocialController
    # The shape of the one-time key of the form, and how long its lock stays.
    KEY = /\A\h{32}\z/
    KEY_LOCK_TTL = 1.day.to_i

    # How much longer than its schedule a photo stays in Redis. ⚠️ Each story waits for the one before it,
    # and each one can use its full retry window.
    KEEP_MARGIN = (StoryDraft::MAX_STORIES * 6).hours + 1.hour

    # POST /social/story
    def create
      key = params[:key].to_s
      return head :unprocessable_content unless key.match?(KEY)

      # ⚠️ It renders again and does not redirect, thus the owner keeps the photos and their framing.
      error = Instagram.new.usable? ? story.error : t("admin.social.stories.not_connected")
      if error
        @social = presenter
        @story = StoryPresenter.new(instagram: Instagram.new, stories: story.stories, open: true,
                                    scheduled: story.scheduled?, date: params[:date], time: params[:time])
        flash.now[:alert] = error
        return render :show, status: :unprocessable_content
      end

      post_stories(key) if $redis.set("instagram:story:#{key}", "1", nx: true, ex: KEY_LOCK_TTL)
      redirect_to social_path(type: "story"), status: :see_other, notice: story_notice
    end

    private

    def story = @story_draft ||= StoryDraft.new(params)

    # ⚠️ Only the first story is in the schedule. Its job adds the next one when it succeeds.
    def post_stories(key)
      at = story.scheduled_at
      SocialPhotos.new.keep(story.photo_ids, ((at ? at - Time.current : 0) + KEEP_MARGIN).to_i)
      payload = story.payload(key)
      at ? InstagramStoriesPostJob.perform_at(at, payload) : InstagramStoriesPostJob.perform_async(payload)
    end

    def story_notice
      at = story.scheduled_at
      return t("admin.social.stories.scheduled", at: format_schedule(at, story.schedule_zone)) if at

      t("admin.social.stories.sent")
    end
  end
end
