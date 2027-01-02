# Posts the comment of the owner on one story that is already public.
#
# ⚠️ It is a job of its own, thus a comment that fails does not post the story again and does not stop the
# stories after it.
class InstagramCommentJob < ApplicationJob
  # ⚠️ This must stay shorter than Instagram::STATE_TTL. A comment that is late has less value.
  sidekiq_options retry_for: 1.hour

  # @param story_id [String] The id of the story at Meta.
  # @param message [String]
  # @param key [String] The key of the story in its draft.
  def perform(story_id, message, key)
    Instagram.new.post_comment!(story_id: story_id, message: message, idempotency_key: key)
    Rails.logger.info("InstagramCommentJob: commented on the story #{story_id}")
  end
end
